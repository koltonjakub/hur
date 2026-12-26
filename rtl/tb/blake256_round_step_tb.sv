`timescale 1ns / 1ps

// Self-checking testbench of blake256_round_step. Vectors: round_step.mem from
// sw/model/gen_vectors.py, one record = diag v[16] mc[8] v_next[16].
// Records 0..27 are the compression of the one-zero-byte message of blake.pdf C.1,
// the remaining 100 are random states.
module blake256_round_step_tb;

    localparam int N_CASES = 128;
    localparam int REC_W   = 41;

    // State after round 1 (blake.pdf Appendix C.1), word 0 first. Independent of the model.
    localparam logic [31:0] PDF_ROUND1 [16] = '{
        32'hE78B8DFE, 32'h150054E7, 32'hCABC8992, 32'hD15E8984,
        32'h0669DF2A, 32'h084E66E3, 32'hA516C4B3, 32'h339DED5B,
        32'h26051FB7, 32'h09D18B27, 32'h3A2E8FA8, 32'h488C6059,
        32'h13E513E6, 32'hB37ED53E, 32'h16CAC7B9, 32'h75AF6DF6};

    logic [31:0]  mem [0:N_CASES*REC_W-1];
    logic [511:0] v;
    logic [255:0] mc;
    logic         diag;
    logic [511:0] v_next;

    int checks = 0;
    int errors = 0;

    blake256_round_step dut (.*);

    task automatic check(input int idx, input int word,
                         input logic [31:0] expected, input logic [31:0] actual);
        checks++;
        // An unknown expected value means the vector file was not loaded.
        if ($isunknown(expected) || actual !== expected) begin
            errors++;
            $display("case %0d, v_next[%0d]: expected %08h, got %08h",
                     idx, word, expected, actual);
        end
    endtask

    // Drive the inputs of record k and wait for the outputs to settle.
    task automatic apply(input int k);
        int base;
        base = REC_W * k;
        diag = mem[base][0];
        for (int i = 0; i < 16; i++) v[32*i +: 32]  = mem[base + 1 + i];
        for (int i = 0; i < 8; i++)  mc[32*i +: 32] = mem[base + 17 + i];
        #10;
    endtask

    initial begin
        $readmemh("round_step.mem", mem);
        for (int k = 0; k < N_CASES; k++) begin
            apply(k);
            for (int i = 0; i < 16; i++)
                check(k, i, mem[REC_W*k + 25 + i], v_next[32*i +: 32]);
        end

        // Record 1 is the diagonal step of round 0, so its output ends round 1 of the PDF.
        apply(1);
        for (int i = 0; i < 16; i++)
            check(1, i, PDF_ROUND1[i], v_next[32*i +: 32]);

        if (errors == 0 && checks == 16*(N_CASES + 1))
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #(20*N_CASES);
        $display("TEST FAILED (%0d)", errors + 1);
        $finish;
    end

endmodule
