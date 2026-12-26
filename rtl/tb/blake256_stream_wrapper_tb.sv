`timescale 1ns / 1ps

// Self-checking testbench of blake256_stream_wrapper: full batches as the DMA sends
// them, for N_LANES = 1, 2 and 8 with a reduced lane FIFO, plus a throughput run with
// 8 lanes and the default FIFO.
// Messages: the golden vectors of PLAN.md 2.4, padded here, and the batch of
// stream_in.mem / stream_out.mem (sw/model/gen_vectors.py).
module blake256_stream_wrapper_tb;

    logic done_1, done_2, done_8, done_t;
    int   errors_1, errors_2, errors_8, errors_t;

    wrapper_check #(.N_LANES(1)) u1 (.done(done_1), .errors(errors_1));
    wrapper_check #(.N_LANES(2)) u2 (.done(done_2), .errors(errors_2));
    wrapper_check #(.N_LANES(8)) u8 (.done(done_8), .errors(errors_8));
    wrapper_check #(.N_LANES(8), .FIFO_DEPTH(512), .THROUGHPUT(1))
        ut (.done(done_t), .errors(errors_t));

    initial begin
        int total;
        wait (done_1 === 1'b1 && done_2 === 1'b1 && done_8 === 1'b1 && done_t === 1'b1);
        total = errors_1 + errors_2 + errors_8 + errors_t;
        if (total == 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", total);
        $finish;
    end

    // Watchdog
    initial begin
        #5_000_000;
        $display("TEST FAILED (%0d)", errors_1 + errors_2 + errors_8 + errors_t + 1);
        $finish;
    end

endmodule

// One accelerator with its stimulus and checks.
// Normal run: batches of the 12 golden messages, then of 1, 7, 8 and 9 messages, then
// stream_in.mem twice; in four passes: no stalls, input gaps, output backpressure, both.
// The message of 1024 bytes is larger than the reduced FIFO.
// THROUGHPUT run: one batch of 64 messages of 1 KB without stalls.
module wrapper_check #(
    parameter int N_LANES    = 8,
    parameter int FIFO_DEPTH = 16,
    parameter bit THROUGHPUT = 0
) (
    output logic done,
    output int   errors
);

    localparam int N_GOLDEN = 12;
    localparam int N_MSGS   = 11;
    localparam int N_BEATS  = 155;
    localparam int N_TP     = 64;           // messages of the throughput run
    localparam int TP_BEATS = 69;           // header + 17 blocks
    localparam int SEED     = 2026;

    // Golden messages: length in bytes and filling (ramp: byte i = i & 0xFF, else zero).
    // Entry 3 is "abc".
    localparam int G_LEN  [N_GOLDEN] = '{1, 72, 0, 3, 54, 55, 56, 64, 65, 119, 120, 1024};
    localparam bit G_RAMP [N_GOLDEN] = '{0, 0,  0, 0, 1,  1,  1,  1,  1,  1,   1,   1};
    // Digests, h0 first
    localparam logic [255:0] G_DIGEST [N_GOLDEN] = '{
        256'h0ce8d4ef4dd7cd8d62dfded9d4edb0a774ae6a41929a74da23109e8f11139c87,
        256'hd419bad32d504fb7d44d460c42c5593fe544fa4c135dec31e21bd9abdcc22d41,
        256'h716f6e863f744b9ac22c97ec7b76ea5f5908bc5b2f67c61510bfc4751384ea7a,
        256'h1833a9fa7cf4086bd5fda73da32e5a1d75b4c3f89d5c436369f9d78bb2da5c28,
        256'h6df0b232d9b4e86db83389705549c7f562b0700f7832d8a45062c7a87f550b59,
        256'hd7ec78bc615d99e41d371cf6401449969144b5f789bde014a9aeafd8987257f2,
        256'h26ca422697c9fabc642129b1a5669be07fb0a3c31f14f1c7859e048ad5958e44,
        256'h4432b2c1e983b0c326583516920f3949c2acf5d85a99353601228cab40c867bc,
        256'h106cdd00dc14e257b1130d026b9fcc2c5ecbaae08fec13af0002ad6054c7bbd5,
        256'h7271691baf3f4ea7795006522897316eccd614816fa4fe10c546c11e882ac016,
        256'h6b4831d9c2ab2403b17ce7063f804ce559db6951563678294acd9a0a418bab35,
        256'h5b777ed91075b5af6c9e00fe8d441536d83ea44a250d3b5bc5b70294c002505e};

    logic         clk = 1'b0;
    logic         resetn = 1'b0;
    logic [127:0] s_axis_tdata = '0;
    logic [15:0]  s_axis_tkeep = 16'hFFFF;
    logic         s_axis_tvalid = 1'b0;
    logic         s_axis_tready;
    logic         s_axis_tlast = 1'b0;
    logic [127:0] m_axis_tdata;
    logic [15:0]  m_axis_tkeep;
    logic         m_axis_tvalid;
    logic         m_axis_tready = 1'b0;
    logic         m_axis_tlast;

    logic [127:0] beats_in  [0:N_BEATS-1];
    logic [127:0] beats_out [0:2*N_MSGS-1];

    logic [128:0] stream [$];               // input beats to send: {last, data}
    logic [128:0] expected [$];             // output beats to come: {last, data}

    int checks = 0;
    int pass = 0;
    int clocks = 0;
    int n_in = 0;                           // input beats accepted
    int n_out = 0;                          // output beats received
    int steady_from = 0, steady_to = 0;     // clocks of input beats 16 and 56 messages in
    int seed_in = SEED + N_LANES;
    int seed_out = SEED + 10 + N_LANES;

    logic         waiting = 1'b0;
    logic [128:0] held;

    blake256_stream_wrapper #(.N_LANES(N_LANES), .LANE_FIFO_DEPTH(FIFO_DEPTH)) dut (.*);

    always #5 clk = ~clk;

    task automatic check(input string what, input logic [128:0] want,
                         input logic [128:0] actual);
        checks++;
        // An unknown expected value means a vector file was not loaded.
        if ($isunknown(want) || actual !== want) begin
            errors++;
            $display("N=%0d beat %0d, %s: expected %0h, got %0h",
                     N_LANES, n_out, what, want, actual);
        end
    endtask

    // Append one golden message as header and padded blocks (PLAN.md 2.3 and 4.1).
    task automatic add_golden(input int k, input logic last);
        int length, n_blocks, total;
        byte unsigned padded [];
        logic [127:0] beat;
        logic [63:0] bits;
        length   = G_LEN[k];
        n_blocks = (length + 8) / 64 + 1;
        total    = 64 * n_blocks;
        bits     = 8 * length;
        padded   = new[total];                          // zero filled
        for (int i = 0; i < length; i++)
            padded[i] = (k == 3) ? 8'h61 + i : (G_RAMP[k] ? i : 0);
        padded[length]    |= 8'h80;
        padded[total - 9] |= 8'h01;
        for (int i = 0; i < 8; i++)
            padded[total - 1 - i] = bits[8*i +: 8];     // big-endian length

        stream.push_back({1'b0, 32'(k), 32'(n_blocks), bits});
        for (int b = 0; b < total; b += 16) begin
            for (int i = 0; i < 16; i++) beat[8*i +: 8] = padded[b + i];
            stream.push_back({last && b == total - 16, beat});
        end
    endtask

    // Two output beats of a digest given h0 first: every word byte-swapped.
    task automatic expect_digest(input logic [255:0] value, input logic last);
        logic [127:0] beat;
        for (int half = 0; half < 2; half++) begin
            for (int j = 0; j < 4; j++) begin
                logic [31:0] w;
                w = value[32*(7 - 4*half - j) +: 32];
                beat[32*j +: 32] = {w[7:0], w[15:8], w[23:16], w[31:24]};
            end
            expected.push_back({last && half == 1, beat});
        end
    endtask

    // Batch of count golden messages, starting at entry first (wrapping around).
    task automatic add_batch(input int first, input int count);
        for (int n = 0; n < count; n++) begin
            int k;
            k = (first + n) % N_GOLDEN;
            add_golden(k, n == count - 1);
            expect_digest(G_DIGEST[k], n == count - 1);
        end
    endtask

    // The batch of the vector files.
    task automatic add_file_batch;
        for (int i = 0; i < N_BEATS; i++)
            stream.push_back({i == N_BEATS - 1, beats_in[i]});
        for (int i = 0; i < 2*N_MSGS; i++)
            expected.push_back({i == 2*N_MSGS - 1, beats_out[i]});
    endtask

    // Output side: ready changes on the falling edge.
    always @(negedge clk)
        m_axis_tready <= pass[1] ? {$random(seed_out)} % 40 == 0 : 1'b1;

    // Monitor: sees the values from just before each clock edge.
    always @(posedge clk) begin
        clocks++;
        if (resetn) begin
            if (s_axis_tvalid && s_axis_tready) begin
                if (n_in == 16 * TP_BEATS) steady_from = clocks;
                if (n_in == 56 * TP_BEATS) steady_to = clocks;
                n_in++;
            end

            if (waiting) begin
                check("tvalid dropped", 1, m_axis_tvalid);
                check("beat changed", held, {m_axis_tlast, m_axis_tdata});
            end
            waiting = m_axis_tvalid && !m_axis_tready;
            held    = {m_axis_tlast, m_axis_tdata};

            if (m_axis_tvalid && m_axis_tready) begin
                if (expected.size() == 0)
                    check("output nobody asked for", 0, 1);
                else
                    check("tlast, tdata", expected.pop_front(), {m_axis_tlast, m_axis_tdata});
                check("tkeep", 16'hFFFF, m_axis_tkeep);
                n_out++;
            end
        end
    end

    // Send everything in the stream queue and wait for all digests. Returns the
    // number of clocks from the first input beat to the last output beat.
    task automatic run(output int took);
        int start;
        start = clocks;
        while (stream.size() > 0) begin
            while (pass[0] && {$random(seed_in)} % 4 != 0) begin
                s_axis_tvalid = 1'b0;
                @(negedge clk);
            end
            s_axis_tvalid = 1'b1;
            {s_axis_tlast, s_axis_tdata} = stream.pop_front();
            do @(posedge clk); while (!s_axis_tready);
            @(negedge clk);
        end
        s_axis_tvalid = 1'b0;
        while (expected.size() > 0) @(negedge clk);
        took = clocks - start;
    endtask

    initial begin
        int took;
        done = 1'b0;
        errors = 0;
        $readmemh("stream_in.mem", beats_in);
        $readmemh("stream_out.mem", beats_out);
        $display("N=%0d seed %0d", N_LANES, SEED);
        repeat (3) @(negedge clk);
        resetn = 1'b1;
        @(negedge clk);     // let tready follow the released reset before driving

        if (THROUGHPUT) begin
            for (int n = 0; n < N_TP; n++) begin
                add_golden(11, n == N_TP - 1);              // ramp(1024)
                expect_digest(G_DIGEST[11], n == N_TP - 1);
            end
            run(took);
            $display("throughput: %0d messages of 1 KB, %0d input beats, %0d clocks",
                     N_TP, N_TP * TP_BEATS, took);
            // Steady state: message bytes per clock against the payload share 68/69
            $display("steady state: %0d data beats in %0d clocks",
                     40 * (TP_BEATS - 1), steady_to - steady_from);
            check("at least 97 % of the stream rate in steady state",
                  1, 100 * 40 * (TP_BEATS - 1) >= 97 * (steady_to - steady_from));
        end else begin
            for (pass = 0; pass < 4; pass++) begin
                add_batch(0, N_GOLDEN);
                run(took);
                $display("N=%0d pass %0d: golden batch %0d clocks", N_LANES, pass, took);
                // Batches follow each other without waiting.
                add_batch(3, 1);
                add_batch(0, 7);
                add_batch(5, 8);
                add_batch(2, 9);
                add_file_batch();
                add_file_batch();
                run(took);
                $display("N=%0d pass %0d: six further batches %0d clocks", N_LANES, pass, took);
            end
        end
        repeat (100) @(negedge clk);
        done = checks > 0;
    end

endmodule
