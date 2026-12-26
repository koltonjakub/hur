`timescale 1ns / 1ps

// Self-checking testbench of blake256_g. Vectors: g.mem from sw/model/gen_vectors.py,
// one record = a b c d x y, expected a b c d.
module blake256_g_tb;

    localparam int N_CASES = 1002;
    localparam int REC_W   = 10;

    logic [31:0] mem [0:N_CASES*REC_W-1];
    logic [31:0] a, b, c, d, x, y;
    logic [31:0] a_o, b_o, c_o, d_o;

    int checks = 0;
    int errors = 0;

    blake256_g dut (.*);

    task automatic check(input int idx, input string name,
                         input logic [31:0] expected, input logic [31:0] actual);
        checks++;
        // An unknown expected value means the vector file was not loaded.
        if ($isunknown(expected) || actual !== expected) begin
            errors++;
            $display("case %0d, %s: expected %08h, got %08h", idx, name, expected, actual);
        end
    endtask

    initial begin
        $readmemh("g.mem", mem);
        for (int k = 0; k < N_CASES; k++) begin
            a = mem[REC_W*k + 0];
            b = mem[REC_W*k + 1];
            c = mem[REC_W*k + 2];
            d = mem[REC_W*k + 3];
            x = mem[REC_W*k + 4];
            y = mem[REC_W*k + 5];
            #10;
            check(k, "a", mem[REC_W*k + 6], a_o);
            check(k, "b", mem[REC_W*k + 7], b_o);
            check(k, "c", mem[REC_W*k + 8], c_o);
            check(k, "d", mem[REC_W*k + 9], d_o);
        end

        if (errors == 0 && checks == 4*N_CASES)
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
