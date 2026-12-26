`timescale 1ns / 1ps

// Self-checking testbench of blake256_lane. Each pass sends two batches:
//   A: the golden messages of PLAN.md 2.4, padded here, with the digests from that table
//   B: stream_in.mem, expected digests from stream_out.mem (sw/model/gen_vectors.py)
// Passes: no stalls, input gaps, blocked digest output, both.
module blake256_lane_tb;

    localparam int FIFO_DEPTH = 16;     // small, so that the input gets blocked
    localparam int PERIOD     = 31;
    localparam int N_GOLDEN   = 12;
    localparam int N_MSGS     = 11;
    localparam int N_BEATS    = 155;
    localparam int N_PASSES   = 4;
    localparam int PER_PASS   = N_GOLDEN + N_MSGS;
    localparam int SEED       = 2026;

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
    logic         s_valid = 1'b0;
    logic         s_ready;
    logic [127:0] s_data = '0;
    logic         s_last = 1'b0;
    logic         digest_valid;
    logic         digest_ready = 1'b0;
    logic [255:0] digest;
    logic         digest_last;

    logic [127:0] beats_in  [0:N_BEATS-1];
    logic [127:0] beats_out [0:2*N_MSGS-1];

    logic [128:0] stream [$];           // one pass: {last, data}
    logic [256:0] expected [PER_PASS];  // {last, digest words}

    int checks = 0;
    int errors = 0;
    int n_digests = 0;
    int cycle = 0;
    int last_start = -1;
    int periods = 0;
    int pending_clocks = 0;
    int input_blocked = 0;
    int seed_in = SEED;
    int seed_out = SEED + 1;
    int block_for = 0;                  // clocks the output stays blocked
    logic input_gaps = 1'b0;
    logic blocked_output = 1'b0;
    logic measure = 1'b0;

    logic         waiting = 1'b0;
    logic [256:0] held;

    blake256_lane #(.FIFO_DEPTH(FIFO_DEPTH)) dut (.*);

    always #5 clk = ~clk;

    task automatic check(input string what, input int expected_value, input int actual);
        checks++;
        if (actual !== expected_value) begin
            errors++;
            $display("digest %0d, %s: expected %08h, got %08h",
                     n_digests, what, expected_value, actual);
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

    function automatic logic [31:0] swap(input logic [31:0] w);
        return {w[7:0], w[15:8], w[23:16], w[31:24]};
    endfunction

    // Output side: ready changes on the falling edge. When blocked, it stays low for
    // up to 300 clocks and then opens for one clock.
    always @(negedge clk) begin
        if (!blocked_output) begin
            digest_ready <= 1'b1;
        end else if (block_for > 0) begin
            block_for    <= block_for - 1;
            digest_ready <= 1'b0;
        end else begin
            block_for    <= {$random(seed_out)} % 2 ? {$random(seed_out)} % 300 : 0;
            digest_ready <= 1'b1;
        end
    end

    // Monitor: sees the values from just before each clock edge.
    always @(posedge clk) begin
        cycle++;
        if (resetn) begin
            if (waiting) begin
                check("digest_valid dropped", 1, digest_valid);
                check("digest changed", 1, {digest_last, digest} === held);
            end
            waiting = digest_valid && !digest_ready;
            held    = {digest_last, digest};

            if (digest_valid && digest_ready) begin
                int k;
                k = n_digests % PER_PASS;
                for (int i = 0; i < 8; i++)
                    check($sformatf("h%0d", i), expected[k][32*i +: 32], digest[32*i +: 32]);
                check("digest_last", expected[k][256], digest_last);
                n_digests++;
            end

            if (dut.pending) pending_clocks++;
            if (s_valid && !s_ready) input_blocked++;

            // Without stalls a block starts every 31 clocks, also across messages.
            if (dut.start) begin
                if (measure && last_start >= 0) begin
                    check("clocks between blocks", PERIOD, cycle - last_start);
                    periods++;
                end
                last_start = cycle;
            end
        end
    end

    // Input side: inputs change on the falling edge.
    task automatic send_stream;
        foreach (stream[i]) begin
            while (input_gaps && {$random(seed_in)} % 4 != 0) begin
                s_valid = 1'b0;
                @(negedge clk);
            end
            s_valid = 1'b1;
            {s_last, s_data} = stream[i];
            while (!s_ready) @(negedge clk);
            @(negedge clk);
        end
        s_valid = 1'b0;
    endtask

    initial begin
        $readmemh("stream_in.mem", beats_in);
        $readmemh("stream_out.mem", beats_out);
        $display("seed %0d", SEED);

        // Batch A
        for (int k = 0; k < N_GOLDEN; k++) begin
            add_golden(k, k == N_GOLDEN - 1);
            for (int i = 0; i < 8; i++)
                expected[k][32*i +: 32] = G_DIGEST[k][32*(7-i) +: 32];
            expected[k][256] = k == N_GOLDEN - 1;
        end
        // Batch B
        for (int i = 0; i < N_BEATS; i++)
            stream.push_back({i == N_BEATS - 1, beats_in[i]});
        for (int k = 0; k < N_MSGS; k++) begin
            // Unknown words mean a vector file was not loaded.
            check("vectors loaded", 0, $isunknown({beats_out[2*k], beats_out[2*k+1]}));
            for (int i = 0; i < 8; i++)
                expected[N_GOLDEN + k][32*i +: 32] = swap(beats_out[2*k + i/4][32*(i%4) +: 32]);
            expected[N_GOLDEN + k][256] = k == N_MSGS - 1;
        end

        repeat (3) @(negedge clk);
        resetn = 1'b1;
        @(negedge clk);     // let s_ready follow the released reset before driving

        for (int pass = 0; pass < N_PASSES; pass++) begin
            input_gaps     = pass[0];
            blocked_output = pass[1];
            measure        = pass == 0;
            last_start     = -1;
            send_stream();
            while (n_digests < (pass + 1) * PER_PASS) @(negedge clk);
            measure = 1'b0;
        end
        repeat (200) @(negedge clk);

        check("digests", N_PASSES * PER_PASS, n_digests);
        check("periods measured", 1, periods > 50);
        check("a digest had to wait in h_next", 1, pending_clocks > 0);
        check("the input was blocked", 1, input_blocked > 0);
        if (errors == 0 && checks > 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #2_000_000;
        $display("TEST FAILED (%0d)", errors + 1);
        $finish;
    end

endmodule
