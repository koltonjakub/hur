`timescale 1ns / 1ps

// Self-checking testbench of axis_msg_distributor for N_LANES = 1, 3 and 4.
// Stimulus: the batch of stream_in.mem (messages of 1 to 17 blocks), sent twice
// per pass, so the lane pointer has to continue across batches.
module axis_msg_distributor_tb;

    logic done_1, done_3, done_4;
    int   errors_1, errors_3, errors_4;

    distributor_check #(.N_LANES(1)) u1 (.done(done_1), .errors(errors_1));
    distributor_check #(.N_LANES(3)) u3 (.done(done_3), .errors(errors_3));
    distributor_check #(.N_LANES(4)) u4 (.done(done_4), .errors(errors_4));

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

// One distributor with its stimulus and checks.
// Passes: no stalls, input gaps, random lane ready, one lane stalled for long times.
module distributor_check #(
    parameter int N_LANES = 4
) (
    output logic done,
    output int   errors
);

    localparam int N_BEATS  = 155;
    localparam int N_MSGS   = 11;
    localparam int N_PASSES = 4;
    localparam int PER_PASS = 2 * N_BEATS;
    localparam int SEED     = 2026;

    logic [127:0] beats [0:N_BEATS-1];

    logic               clk = 1'b0;
    logic               resetn = 1'b0;
    logic [127:0]       s_axis_tdata = '0;
    logic               s_axis_tvalid = 1'b0;
    logic               s_axis_tready;
    logic               s_axis_tlast = 1'b0;
    logic [127:0]       lane_data;
    logic               lane_last;
    logic [N_LANES-1:0] lane_valid;
    logic [N_LANES-1:0] lane_ready = '0;

    int checks = 0;
    int seed_in = SEED + N_LANES;
    int seed_out = SEED + 10 + N_LANES;
    int pass = 0;
    int clocks = 0;

    int n_beats = 0;        // beats accepted
    int n_msgs = 0;         // messages completed, over all batches
    int left = 0;           // data beats left of the current message

    axis_msg_distributor #(.N_LANES(N_LANES)) dut (.*);

    always #5 clk = ~clk;

    task automatic check(input string what, input logic [127:0] expected,
                         input logic [127:0] actual);
        checks++;
        if ($isunknown(expected) || actual !== expected) begin
            errors++;
            $display("N=%0d beat %0d, %s: expected %0h, got %0h",
                     N_LANES, n_beats, what, expected, actual);
        end
    endtask

    // Lane side: ready changes on the falling edge.
    always @(negedge clk) begin
        for (int i = 0; i < N_LANES; i++) begin
            case (pass)
                2:       lane_ready[i] <= {$random(seed_out)} % 3 == 0;
                // lane 0 (the last lane for N > 1) is closed for 200 of every 220 clocks
                3:       lane_ready[i] <= (i != N_LANES - 1) || (clocks % 220 < 20);
                default: lane_ready[i] <= 1'b1;
            endcase
        end
    end

    // Monitor: sees the values from just before each clock edge.
    always @(posedge clk) begin
        clocks++;
        if (resetn) begin
            int want;
            want = n_msgs % N_LANES;
            // valid goes to the lane of the current message only, ready comes from it
            check("lane_valid", s_axis_tvalid ? 1 << want : 0, lane_valid);
            check("s_axis_tready", lane_ready[want], s_axis_tready);

            if (s_axis_tvalid && s_axis_tready) begin
                check("lane_data", beats[n_beats % N_BEATS], lane_data);
                check("lane_last", n_beats % N_BEATS == N_BEATS - 1, lane_last);
                if (left == 0) begin
                    left = 4 * beats[n_beats % N_BEATS][95:64];
                end else begin
                    left--;
                    if (left == 0)
                        n_msgs++;
                end
                n_beats++;
            end
        end
    end

    // Input side: inputs change on the falling edge.
    task automatic send_batch;
        for (int i = 0; i < N_BEATS; i++) begin
            while (pass == 1 && {$random(seed_in)} % 2 == 0) begin
                s_axis_tvalid = 1'b0;
                s_axis_tdata  = '1;         // must be ignored
                @(negedge clk);
            end
            s_axis_tvalid = 1'b1;
            s_axis_tdata  = beats[i];
            s_axis_tlast  = i == N_BEATS - 1;
            // tready follows lane_ready, which changes on the falling edge, so the
            // transfer is decided at the rising edge.
            do @(posedge clk); while (!s_axis_tready);
            @(negedge clk);
        end
        s_axis_tvalid = 1'b0;
    endtask

    initial begin
        time t0;
        done = 1'b0;
        errors = 0;
        $readmemh("stream_in.mem", beats);
        $display("N=%0d seed %0d", N_LANES, SEED);
        repeat (3) @(negedge clk);
        resetn = 1'b1;
        @(negedge clk);     // let tready follow the released reset before driving

        for (pass = 0; pass < N_PASSES; pass++) begin
            @(negedge clk);
            t0 = $time;
            send_batch();
            send_batch();
            // Without stalls: one beat per clock.
            if (pass == 0)
                check("clocks without stalls", PER_PASS, ($time - t0) / 10);
        end

        check("beats", N_PASSES * PER_PASS, n_beats);
        check("messages", N_PASSES * 2 * N_MSGS, n_msgs);
        done = checks > 0;
    end

endmodule
