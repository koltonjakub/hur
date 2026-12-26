`timescale 1ns / 1ps

// Self-checking testbench of axis_sync_fifo with a small, non-power-of-two DEPTH.
// Every word that goes in is kept in a queue and compared with what comes out.
module axis_sync_fifo_tb;

    localparam int DATA_W   = 129;
    localparam int DEPTH    = 5;
    localparam int CAPACITY = DEPTH + 1;    // RAM + output register
    localparam int SEED     = 2026;

    logic              clk = 1'b0;
    logic              resetn = 1'b0;
    logic              s_valid = 1'b0;
    logic              s_ready;
    logic [DATA_W-1:0] s_data = '0;
    logic              m_valid;
    logic              m_ready = 1'b0;
    logic [DATA_W-1:0] m_data;

    int checks = 0;
    int errors = 0;
    int seed = SEED;
    int n_in = 0;           // words accepted
    int n_out = 0;          // words delivered
    int full_clocks = 0;
    int empty_clocks = 0;

    logic [DATA_W-1:0] expected [$];
    logic              taken = 1'b0;    // the input word was accepted at the last edge
    logic              waiting = 1'b0;  // output offered but not accepted at the last edge
    logic [DATA_W-1:0] held;

    axis_sync_fifo #(.DATA_W(DATA_W), .DEPTH(DEPTH)) dut (.*);

    always #5 clk = ~clk;

    task automatic check(input string what, input logic [DATA_W-1:0] want,
                         input logic [DATA_W-1:0] actual);
        checks++;
        if ($isunknown(want) || actual !== want) begin
            errors++;
            $display("word %0d, %s: expected %0h, got %0h", n_out, what, want, actual);
        end
    endtask

    // Monitor: sees the values from just before each clock edge.
    always @(posedge clk) begin
        taken = s_valid && s_ready;
        if (!resetn) begin
            expected.delete();
            waiting = 1'b0;
        end else begin
            check("s_ready", expected.size() < CAPACITY, s_ready);
            if (expected.size() == 0) begin
                check("m_valid when empty", 0, m_valid);
                empty_clocks++;
            end
            if (expected.size() == CAPACITY)
                full_clocks++;

            if (waiting) begin
                check("m_valid dropped", 1, m_valid);
                check("m_data changed", held, m_data);
            end
            waiting = m_valid && !m_ready;
            held = m_data;

            if (m_valid && m_ready) begin
                if (expected.size() == 0)
                    check("output without input", 0, 1);
                else
                    check("m_data", expected.pop_front(), m_data);
                n_out++;
            end
            if (taken) begin
                expected.push_back(s_data);
                n_in++;
            end
        end
    end

    // One clock of traffic: offer a word with p_in %, accept one with p_out %.
    // An offered word stays on the input until it is taken.
    task automatic cycle(input int p_in, input int p_out);
        if (!s_valid || taken) begin
            s_valid = {$random(seed)} % 100 < p_in;
            s_data  = {$random(seed), $random(seed), $random(seed), $random(seed),
                       $random(seed)};
        end
        m_ready = {$random(seed)} % 100 < p_out;
        @(negedge clk);
    endtask

    task automatic reset;
        resetn  = 1'b0;
        s_valid = 1'b0;
        m_ready = 1'b0;
        repeat (2) @(negedge clk);
        resetn = 1'b1;
        @(negedge clk);
    endtask

    initial begin
        int start_in, start_out;
        $display("seed %0d", SEED);
        @(negedge clk);
        reset();

        // Latency into an empty FIFO: written at one edge, visible after the next one.
        cycle(100, 0);
        check("m_valid after one clock", 0, m_valid);
        cycle(0, 0);
        check("m_valid after two clocks", 1, m_valid);
        cycle(0, 100);

        // Fill: exactly CAPACITY words are accepted.
        start_in = n_in;
        repeat (3 * DEPTH) cycle(100, 0);
        check("words accepted when filling", CAPACITY, n_in - start_in);
        check("full", 0, s_ready);

        // Drain, one word per clock. The word still offered is dropped first.
        s_valid = 1'b0;
        start_out = n_out;
        repeat (CAPACITY) cycle(0, 100);
        check("words drained", CAPACITY, n_out - start_out);
        check("empty", 0, m_valid);

        // Simultaneous write and read: one word per clock after the two-clock latency.
        start_out = n_out;
        repeat (100) cycle(100, 100);
        check("words passed in 100 clocks", 98, n_out - start_out);
        repeat (CAPACITY) cycle(0, 100);

        // Random traffic: balanced, mostly writing, mostly reading.
        repeat (1000) cycle(50, 50);
        repeat (1000) cycle(90, 30);
        repeat (1000) cycle(30, 90);
        repeat (3 * CAPACITY) cycle(0, 100);
        check("nothing left", 0, expected.size());
        check("full was reached", 1, full_clocks > 0);
        check("empty was reached", 1, empty_clocks > 0);

        // Reset discards the content.
        repeat (DEPTH) cycle(100, 0);
        reset();
        check("m_valid after reset", 0, m_valid);
        repeat (50) cycle(100, 100);

        if (errors == 0 && checks > 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED (%0d)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #100000;
        $display("TEST FAILED (%0d)", errors + 1);
        $finish;
    end

endmodule
