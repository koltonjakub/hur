`timescale 1ns / 1ps

// Self-checking testbench of blake256_compress. Vectors: compress.mem from
// sw/model/gen_vectors.py, one record = h[8] m[16] t_lo t_hi h_next[8].
// Records 0..2 are the blocks of the two messages of blake.pdf C.1, the rest are random
// (with t above 2^32).
// Pass 0 offers blocks back to back, pass 1 with random gaps, pass 2 sends every block
// twice in a row (unchanged inputs from one block to the next).
module blake256_compress_tb;

    localparam int N_CASES = 23;
    localparam int REC_W   = 34;
    localparam int PERIOD  = 31;
    localparam int SEED    = 2026;

    // Digests from blake.pdf Appendix C.1 (h0 first), independent of the model.
    localparam logic [255:0] PDF_1_BYTE =
        256'h0ce8d4ef_4dd7cd8d_62dfded9_d4edb0a7_74ae6a41_929a74da_23109e8f_11139c87;
    localparam logic [255:0] PDF_72_BYTES =
        256'hd419bad3_2d504fb7_d44d460c_42c5593f_e544fa4c_135dec31_e21bd9ab_dcc22d41;

    logic [31:0]  mem [0:N_CASES*REC_W-1];
    logic         clk = 1'b0;
    logic         resetn = 1'b0;
    logic         start_valid = 1'b0;
    logic         start_ready;
    logic [255:0] h;
    logic [511:0] m;
    logic [63:0]  t;
    logic         done;
    logic [255:0] h_next;

    int checks = 0;
    int errors = 0;
    int cycle = 0;
    int accepted = 0;
    int finished = 0;
    int accept_cycle = 0;
    int seed = SEED;
    logic [255:0] held;
    logic         done_before = 1'b0;

    blake256_compress dut (.*);

    always #5 clk = ~clk;

    task automatic check(input string what, input int idx,
                         input logic [31:0] expected, input logic [31:0] actual);
        checks++;
        // An unknown expected value means the vector file was not loaded.
        if ($isunknown(expected) || actual !== expected) begin
            errors++;
            $display("block %0d, %s: expected %08h, got %08h", idx, what, expected, actual);
        end
    endtask

    // Record that produces result number n: passes 0 and 1, then pass 2 (pairs).
    function automatic int record_of(input int n);
        return (n < 2*N_CASES) ? n % N_CASES : (n - 2*N_CASES) / 2;
    endfunction

    // Monitor: sees the values from just before each clock edge.
    always @(posedge clk) begin
        cycle++;
        if (resetn) begin
            if (done) begin
                int k;
                k = record_of(finished);
                // done is set at edge 30, so it is first seen at edge 31.
                check("clocks from accept to done", finished, PERIOD, cycle - accept_cycle);
                check("done is one clock", finished, 0, done_before);
                for (int i = 0; i < 8; i++) begin
                    check($sformatf("h_next[%0d]", i), finished,
                          mem[REC_W*k + 26 + i], h_next[32*i +: 32]);
                    if (k == 0)
                        check("PDF 1-byte digest", finished,
                              PDF_1_BYTE[32*(7-i) +: 32], h_next[32*i +: 32]);
                    if (k == 2)
                        check("PDF 72-byte digest", finished,
                              PDF_72_BYTES[32*(7-i) +: 32], h_next[32*i +: 32]);
                end
                held = h_next;
                finished++;
            end else if (finished > 0) begin
                for (int i = 0; i < 8; i++)
                    check("h_next not stable", finished, held[32*i +: 32], h_next[32*i +: 32]);
            end

            // While a block is in the core, no other may be accepted.
            if (accepted > finished)
                check("start_ready while busy", accepted, 0, start_ready);

            if (start_valid && start_ready) begin
                // Back-to-back starts of the first pass
                if (accepted > 0 && accepted < N_CASES)
                    check("period", accepted, PERIOD, cycle - accept_cycle);
                accept_cycle = cycle;
                accepted++;
            end
            done_before = done;
        end
    end

    // Inputs that must be ignored
    task automatic drive_junk;
        for (int i = 0; i < 8; i++)  h[32*i +: 32] = $random(seed);
        for (int i = 0; i < 16; i++) m[32*i +: 32] = $random(seed);
        t = {$random(seed), $random(seed)};
    endtask

    // Offer record k and return after the edge that accepts it.
    task automatic send(input int k);
        for (int i = 0; i < 8; i++)  h[32*i +: 32] = mem[REC_W*k + i];
        for (int i = 0; i < 16; i++) m[32*i +: 32] = mem[REC_W*k + 8 + i];
        t = {mem[REC_W*k + 25], mem[REC_W*k + 24]};
        start_valid = 1'b1;
        while (!start_ready) @(negedge clk);
        @(negedge clk);
    endtask

    // Driver: inputs change on the falling edge.
    initial begin
        $readmemh("compress.mem", mem);
        $display("seed %0d", SEED);
        repeat (3) @(negedge clk);
        resetn = 1'b1;

        // Pass 0: start_valid stays high, the next block is already on the inputs while busy.
        for (int k = 0; k < N_CASES; k++) send(k);

        // Pass 1: all blocks again, each offered after a random pause of 0..40 clocks
        // (fixed seed). During the pause start_valid is low and h, m, t get random values,
        // which the core must ignore. The pause starts right after the previous accept,
        // so the core is left idle only when the pause is longer than about 30 clocks;
        // otherwise the block arrives while the core is busy and waits.
        // {$random(seed)} is unsigned, so the remainder is never negative.
        for (int k = 0; k < N_CASES; k++) begin
            int gap;
            start_valid = 1'b0;
            gap = {$random(seed)} % 41;
            repeat (gap) begin
                drive_junk();
                @(negedge clk);
            end
            send(k);
        end

        // Pass 2: the same block twice in a row.
        for (int k = 0; k < N_CASES; k++) begin
            send(k);
            send(k);
        end
        start_valid = 1'b0;
        drive_junk();
        repeat (2*PERIOD) @(negedge clk);

        check("blocks accepted", 0, 4*N_CASES, accepted);
        check("blocks finished", 0, 4*N_CASES, finished);
        if (errors == 0 && checks > 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #(10 * 200 * N_CASES);
        $display("TEST FAILED (%0d)", errors + 1);
        $finish;
    end

endmodule
