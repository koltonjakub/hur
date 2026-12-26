`timescale 1ns / 1ps

// Self-checking testbench of blake256_counter_gen. Vectors: counter_gen.mem from
// sw/model/gen_vectors.py, one record = len_lo len_hi n (length in bits), then
// t_lo t_hi of the first n blocks. The last record is longer than 2^32 bits.
module blake256_counter_gen_tb;

    localparam int N_CASES = 12;
    localparam int N_WORDS = 116;
    localparam int SEED    = 2026;

    logic [31:0] mem [0:N_WORDS-1];
    logic        clk = 1'b0;
    logic        msg_start = 1'b0;
    logic [63:0] len_bits = '0;
    logic        advance = 1'b0;
    logic [63:0] t;

    int checks = 0;
    int errors = 0;
    int seed = SEED;

    blake256_counter_gen dut (.*);

    always #5 clk = ~clk;

    task automatic check(input int idx, input int block, input logic [63:0] expected);
        checks++;
        // An unknown expected value means the vector file was not loaded.
        if ($isunknown(expected) || t !== expected) begin
            errors++;
            $display("case %0d, block %0d: expected t = %0d, got %0d", idx, block, expected, t);
        end
    endtask

    // One-clock msg_start. with_advance checks that msg_start wins.
    task automatic start(input logic [63:0] length, input logic with_advance);
        @(negedge clk);
        msg_start = 1'b1;
        len_bits  = length;
        advance   = with_advance;
        @(negedge clk);
        msg_start = 1'b0;
        advance   = 1'b0;
        len_bits  = {$random(seed), $random(seed)};   // must be ignored now
    endtask

    // Check the current block, check that t holds without advance, then advance.
    task automatic block_is(input int idx, input int block, input logic [63:0] expected);
        check(idx, block, expected);
        repeat ({$random(seed)} % 3) begin
            @(negedge clk);
            check(idx, block, expected);
        end
        advance = 1'b1;
        @(negedge clk);
        advance = 1'b0;
    endtask

    // All records of the vector file
    task automatic run_vectors(input logic with_advance);
        int p, n;
        logic [63:0] length;
        p = 0;
        for (int k = 0; k < N_CASES; k++) begin
            length = {mem[p+1], mem[p]};
            n = mem[p+2];
            p += 3;
            start(length, with_advance);
            for (int i = 0; i < n; i++) begin
                block_is(k, i, {mem[p+1], mem[p]});
                p += 2;
            end
        end
        checks++;
        if (p != N_WORDS) begin
            errors++;
            $display("read %0d words of %0d", p, N_WORDS);
        end
    endtask

    initial begin
        $readmemh("counter_gen.mem", mem);
        $display("seed %0d", SEED);

        run_vectors(1'b0);
        // Again: the first msg_start interrupts the long last message of the first run.
        run_vectors(1'b1);

        // Values from PLAN.md 2.4, independent of the model (lengths in bytes).
        start(8 * 56, 1'b0);                        // padding-only second block
        block_is(100, 0, 448);
        block_is(100, 1, 0);
        block_is(100, 2, 0);                        // stays 0
        start(8 * 119, 1'b0);
        block_is(101, 0, 512);
        block_is(101, 1, 952);

        if (errors == 0 && checks > 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #20000;
        $display("TEST FAILED (%0d)", errors + 1);
        $finish;
    end

endmodule
