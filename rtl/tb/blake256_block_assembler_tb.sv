`timescale 1ns / 1ps

// Self-checking testbench of blake256_block_assembler. Vectors from
// sw/model/gen_vectors.py: stream_in.mem (one batch as sent by the DMA) and
// stream_blocks.mem (m[16] of every block, parsed by the model).
// The batch is sent four times: without stalls, with input gaps, with output
// backpressure and with both.
module blake256_block_assembler_tb;

    localparam int N_MSGS   = 11;
    localparam int N_BEATS  = 155;
    localparam int N_BLOCKS = 36;
    localparam int N_PASSES = 4;
    localparam int SEED     = 2026;

    // Message lengths in bytes, as in gen_vectors.py
    localparam int LENGTHS [N_MSGS] = '{0, 1, 55, 56, 63, 64, 65, 119, 120, 128, 1024};

    logic [127:0] beats [0:N_BEATS-1];
    logic [31:0]  words [0:N_BLOCKS*16-1];

    logic         clk = 1'b0;
    logic         resetn = 1'b0;
    logic         s_valid = 1'b0;
    logic         s_ready;
    logic [127:0] s_data = '0;
    logic         s_last = 1'b0;
    logic         msg_start;
    logic [63:0]  len_bits;
    logic         block_valid;
    logic         block_ready = 1'b0;
    logic [511:0] block;
    logic         block_first, block_final, batch_last;

    int checks = 0;
    int errors = 0;
    int seed_in = SEED;
    int seed_out = SEED + 1;
    logic input_gaps = 1'b0;
    logic backpressure = 1'b0;

    // Position of the expected output
    int n_blocks_out = 0;   // blocks accepted
    int n_starts = 0;       // msg_start pulses
    int msg = 0;            // message of the next block, within the batch
    int blk = 0;            // block of the next block, within the message

    logic         waiting = 1'b0;   // block offered but not accepted at the last edge
    logic [514:0] held;

    blake256_block_assembler dut (.*);

    always #5 clk = ~clk;

    task automatic check(input string what, input logic [63:0] expected,
                         input logic [63:0] actual);
        checks++;
        // An unknown expected value means a vector file was not loaded.
        if ($isunknown(expected) || actual !== expected) begin
            errors++;
            $display("block %0d, %s: expected %0h, got %0h", n_blocks_out, what, expected, actual);
        end
    endtask

    function automatic int blocks_of(input int length);
        return (length + 8) / 64 + 1;
    endfunction

    // Output side: ready changes on the falling edge.
    always @(negedge clk)
        block_ready <= backpressure ? ({$random(seed_out)} % 8 == 0) : 1'b1;

    // Monitor: sees the values from just before each clock edge.
    always @(posedge clk) begin
        if (resetn) begin
            if (msg_start) begin
                check("msg_start without a beat", 1, s_valid && s_ready);
                check("len_bits", 8 * LENGTHS[n_starts % N_MSGS], len_bits);
                n_starts++;
            end

            if (waiting) begin
                check("block_valid dropped", 1, block_valid);
                checks++;
                if ({block, block_first, block_final, batch_last} !== held) begin
                    errors++;
                    $display("block %0d changed while not accepted", n_blocks_out);
                end
            end
            waiting = block_valid && !block_ready;
            held = {block, block_first, block_final, batch_last};

            if (block_valid && block_ready) begin
                int k;
                k = n_blocks_out % N_BLOCKS;
                for (int i = 0; i < 16; i++)
                    check($sformatf("word %0d", i), words[16*k + i], block[32*i +: 32]);
                check("block_first", blk == 0, block_first);
                check("block_final", blk == blocks_of(LENGTHS[msg]) - 1, block_final);
                check("batch_last", k == N_BLOCKS - 1, batch_last);
                check("one msg_start per message", n_blocks_out / N_BLOCKS * N_MSGS + msg + 1,
                      n_starts);
                n_blocks_out++;
                if (blk == blocks_of(LENGTHS[msg]) - 1) begin
                    blk = 0;
                    msg = (msg + 1) % N_MSGS;
                end else begin
                    blk++;
                end
            end
        end
    end

    // Input side: send the whole batch, inputs change on the falling edge.
    task automatic send_batch;
        for (int i = 0; i < N_BEATS; i++) begin
            while (input_gaps && {$random(seed_in)} % 2 == 0) begin
                s_valid = 1'b0;
                s_data  = {4{32'(i)}};      // must be ignored
                s_last  = 1'b1;
                @(negedge clk);
            end
            s_valid = 1'b1;
            s_data  = beats[i];
            s_last  = i == N_BEATS - 1;
            while (!s_ready) @(negedge clk);
            @(negedge clk);
        end
        s_valid = 1'b0;
    endtask

    initial begin
        time t0;
        $readmemh("stream_in.mem", beats);
        $readmemh("stream_blocks.mem", words);
        $display("seed %0d", SEED);
        repeat (3) @(negedge clk);
        resetn = 1'b1;

        for (int pass = 0; pass < N_PASSES; pass++) begin
            input_gaps   = pass[0];
            backpressure = pass[1];
            @(negedge clk);
            t0 = $time;
            send_batch();
            while (n_blocks_out < (pass + 1) * N_BLOCKS) @(negedge clk);
            // Without stalls: one clock per beat plus one per offered block.
            if (pass == 0)
                check("clocks without stalls", N_BEATS + N_BLOCKS, ($time - t0) / 10);
        end

        check("blocks", N_PASSES * N_BLOCKS, n_blocks_out);
        check("messages", N_PASSES * N_MSGS, n_starts);
        if (errors == 0 && checks > 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #(10 * 40 * N_PASSES * N_BEATS);
        $display("TEST FAILED (%0d)", errors + 1);
        $finish;
    end

endmodule
