`timescale 1ns / 1ps

// Self-checking testbench of axis_digest_collector for N_LANES = 1, 3 and 4.
// The 11 digests of stream_out.mem are dealt to lane models in round-robin order;
// the expected output is the file itself. Two batches per pass.
module axis_digest_collector_tb;

    logic done_1, done_3, done_4;
    int   errors_1, errors_3, errors_4;

    collector_check #(.N_LANES(1)) u1 (.done(done_1), .errors(errors_1));
    collector_check #(.N_LANES(3)) u3 (.done(done_3), .errors(errors_3));
    collector_check #(.N_LANES(4)) u4 (.done(done_4), .errors(errors_4));

    initial begin
        wait (done_1 === 1'b1 && done_3 === 1'b1 && done_4 === 1'b1);
        if (errors_1 + errors_3 + errors_4 == 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors_1 + errors_3 + errors_4);
        $finish;
    end

    // Watchdog
    initial begin
        #2_000_000;
        $display("TEST FAILED (%0d)", errors_1 + errors_3 + errors_4 + 1);
        $finish;
    end

endmodule

// One collector with its lane models and checks.
// Passes: all lanes always ready, lanes finishing at random times (so out of order),
// output backpressure, both.
module collector_check #(
    parameter int N_LANES = 4
) (
    output logic done,
    output int   errors
);

    localparam int N_MSGS   = 11;
    localparam int N_PASSES = 4;
    localparam int PER_PASS = 2 * N_MSGS;      // digests
    localparam int SEED     = 2026;

    logic [127:0] beats [0:2*N_MSGS-1];

    logic                   clk = 1'b0;
    logic                   resetn = 1'b0;
    logic [N_LANES-1:0]     lane_valid = '0;
    logic [N_LANES-1:0]     lane_ready;
    logic [256*N_LANES-1:0] lane_digest = '0;
    logic [N_LANES-1:0]     lane_last = '0;
    logic [127:0]           m_axis_tdata;
    logic [15:0]            m_axis_tkeep;
    logic                   m_axis_tvalid;
    logic                   m_axis_tready = 1'b0;
    logic                   m_axis_tlast;

    int checks = 0;
    int seed_lane = SEED + N_LANES;
    int seed_out = SEED + 10 + N_LANES;
    int pass = 0;
    int limit = 0;                  // digests the lanes may offer so far
    int next [N_LANES];             // next digest of each lane
    int n_beats = 0;                // beats received

    logic [N_LANES-1:0] taken = '0;     // handshakes of the last clock edge
    logic               waiting = 1'b0;
    logic [128:0]       held;

    axis_digest_collector #(.N_LANES(N_LANES)) dut (.*);

    always #5 clk = ~clk;

    task automatic check(input string what, input logic [127:0] expected,
                         input logic [127:0] actual);
        checks++;
        // An unknown expected value means the vector file was not loaded.
        if ($isunknown(expected) || actual !== expected) begin
            errors++;
            $display("N=%0d beat %0d, %s: expected %0h, got %0h",
                     N_LANES, n_beats, what, expected, actual);
        end
    endtask

    // Digest words of message k: the stream words with their bytes swapped back.
    function automatic logic [255:0] digest_of(input int k);
        logic [255:0] stream_words, result;
        stream_words = {beats[2*k + 1], beats[2*k]};
        for (int i = 0; i < 8; i++)
            for (int b = 0; b < 4; b++)
                result[32*i + 8*b +: 8] = stream_words[32*i + 8*(3 - b) +: 8];
        return result;
    endfunction

    // Lane models and output ready, on the falling edge. A lane holds its digest
    // until it is taken.
    always @(negedge clk) begin
        for (int i = 0; i < N_LANES; i++) begin
            if (taken[i]) begin
                next[i] += N_LANES;
                lane_valid[i] = 1'b0;
            end
            if (!lane_valid[i]) begin
                lane_digest[256*i +: 256] = '1;     // must not be used
                lane_last[i] = 1'b1;
                if (next[i] < limit && (!pass[0] || {$random(seed_lane)} % 8 == 0)) begin
                    lane_digest[256*i +: 256] = digest_of(next[i] % N_MSGS);
                    lane_last[i]  = next[i] % N_MSGS == N_MSGS - 1;
                    lane_valid[i] = 1'b1;
                end
            end
        end
        taken = '0;
        m_axis_tready = !pass[1] || {$random(seed_out)} % 3 == 0;
    end

    // Monitor: sees the values from just before each clock edge.
    always @(posedge clk) begin
        if (resetn) begin
            int want;
            logic transfer;
            want     = (n_beats / 2) % N_LANES;
            transfer = m_axis_tvalid && m_axis_tready;
            taken    = lane_valid & lane_ready;

            check("m_axis_tvalid", lane_valid[want], m_axis_tvalid);
            // Only the current lane is acknowledged, with the second beat.
            check("acknowledge", (transfer && n_beats % 2) ? 1 << want : 0, taken);

            if (waiting) begin
                check("tvalid dropped", 1, m_axis_tvalid);
                check("beat changed", held, {m_axis_tlast, m_axis_tdata});
            end
            waiting = m_axis_tvalid && !m_axis_tready;
            held    = {m_axis_tlast, m_axis_tdata};

            if (transfer) begin
                check("tdata", beats[n_beats % (2*N_MSGS)], m_axis_tdata);
                check("tkeep", 16'hFFFF, m_axis_tkeep);
                check("tlast", n_beats % (2*N_MSGS) == 2*N_MSGS - 1, m_axis_tlast);
                n_beats++;
            end
        end
    end

    initial begin
        time t0;
        done = 1'b0;
        errors = 0;
        for (int i = 0; i < N_LANES; i++) next[i] = i;
        $readmemh("stream_out.mem", beats);
        $display("N=%0d seed %0d", N_LANES, SEED);
        repeat (3) @(negedge clk);
        resetn = 1'b1;

        for (pass = 0; pass < N_PASSES; pass++) begin
            @(posedge clk);
            t0 = $time;
            limit = (pass + 1) * PER_PASS;
            while (n_beats < 2 * limit) @(posedge clk);
            // Without delays: one beat per clock.
            if (pass == 0)
                check("clocks without stalls", 2 * PER_PASS, ($time - t0) / 10);
        end
        repeat (20) @(negedge clk);

        check("beats", 2 * N_PASSES * PER_PASS, n_beats);
        done = checks > 0;
    end

endmodule
