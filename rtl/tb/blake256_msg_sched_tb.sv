`timescale 1ns / 1ps

// Self-checking testbench of blake256_msg_sched. Vectors: msg_sched.mem from
// sw/model/gen_vectors.py, one record = m[16], then mc[8] for steps 0..27.
// Records 0 and 1 use random messages, record 2 uses m[i] = i.
module blake256_msg_sched_tb;

    localparam int N_CASES = 3;
    localparam int N_STEPS = 28;
    localparam int REC_W   = 16 + 8*N_STEPS;

    logic [31:0]  mem [0:N_CASES*REC_W-1];
    logic         clk = 1'b0;
    logic [511:0] m;
    logic [4:0]   step;
    logic [255:0] mc;

    logic [255:0] seen [N_STEPS];   // outputs of the current record
    logic [255:0] previous;

    int checks = 0;
    int errors = 0;

    blake256_msg_sched dut (.*);

    always #5 clk = ~clk;

    task automatic check(input int idx, input int st, input string what, input int word,
                         input logic [31:0] expected, input logic [31:0] actual);
        checks++;
        // An unknown expected value means the vector file was not loaded.
        if ($isunknown(expected) || actual !== expected) begin
            errors++;
            $display("case %0d, step %0d, %s mc[%0d]: expected %08h, got %08h",
                     idx, st, what, word, expected, actual);
        end
    endtask

    initial begin
        $readmemh("msg_sched.mem", mem);
        for (int k = 0; k < N_CASES; k++) begin
            for (int s = 0; s < N_STEPS; s++) begin
                @(negedge clk);             // inputs change away from the active edge
                previous = mc;
                for (int i = 0; i < 16; i++) m[32*i +: 32] = mem[REC_W*k + i];
                step = 5'(s);

                // Registered output: nothing may change before the clock edge.
                #1;
                if (k != 0 || s != 0)
                    for (int i = 0; i < 8; i++)
                        check(k, s, "before the edge", i, previous[32*i +: 32], mc[32*i +: 32]);

                // One edge later the words of this step must be there.
                @(posedge clk);
                #1;
                for (int i = 0; i < 8; i++)
                    check(k, s, "after the edge", i, mem[REC_W*k + 16 + 8*s + i], mc[32*i +: 32]);
                seen[s] = mc;
            end

            // Between two blocks the step counter goes on to 30 and jumps back to 0.
            // With an unchanged m the words of step 0 must still be selected again.
            for (int s = N_STEPS; s <= 30; s++) begin
                @(negedge clk);
                step = 5'(s);
            end
            @(negedge clk);
            step = 5'd0;
            @(posedge clk);
            #1;
            for (int i = 0; i < 8; i++)
                check(k, 0, "same block again", i, mem[REC_W*k + 16 + i], mc[32*i +: 32]);

            // Rounds 10..13 reuse permutations 0..3.
            for (int s = 20; s < N_STEPS; s++)
                for (int i = 0; i < 8; i++)
                    check(k, s, "repeat of step-20", i, seen[s-20][32*i +: 32], seen[s][32*i +: 32]);
        end

        // Value + hold (all steps but the first) + repeat + same-block checks
        if (errors == 0 && checks == 8*(N_CASES*N_STEPS + N_CASES*N_STEPS - 1 + N_CASES*8 + N_CASES))
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #(20*N_CASES*N_STEPS);
        $display("TEST FAILED (%0d)", errors + 1);
        $finish;
    end

endmodule
