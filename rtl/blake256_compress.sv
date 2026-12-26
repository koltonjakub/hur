// Compression of one 512-bit block (PLAN.md 2.2 and 6.3, blake.pdf 2.1.2), salt = 0.
// Accepts a block on start_valid && start_ready and needs 31 clocks per block:
//   edge 0      latch m and h, load the initial state v
//   edge 1      message schedule registers the words of step 0
//   edges 2-29  28 half-rounds
//   edge 30     h_next and the done pulse
//   edge 31     the next block may be accepted
module blake256_compress
    import blake256_pkg::*;
(
    input  logic         clk,
    input  logic         resetn,
    input  logic         start_valid,
    output logic         start_ready,
    input  logic [255:0] h,
    input  logic [511:0] m,
    input  logic [63:0]  t,
    output logic         done,       // one-clock pulse
    output logic [255:0] h_next      // stable until the next block finishes
);

    localparam logic [4:0] LAST_CNT = 5'd29;

    logic         busy;
    logic [4:0]   cnt;        // clocks since the block was accepted
    logic [511:0] m_q;
    logic [255:0] h_q;
    logic [511:0] v;
    logic [511:0] v_init;
    logic [511:0] v_next;
    logic [255:0] mc;
    logic [255:0] h_final;
    logic         accept;

    assign start_ready = !busy;
    assign accept      = start_valid && start_ready;

    // Initial state, assigned word by word
    always_comb begin
        for (int i = 0; i < 8; i++) v_init[32*i +: 32]     = h[32*i +: 32];
        for (int i = 0; i < 4; i++) v_init[32*(8+i) +: 32] = C[i];
        v_init[32*12 +: 32] = t[31:0]  ^ C[4];
        v_init[32*13 +: 32] = t[31:0]  ^ C[5];
        v_init[32*14 +: 32] = t[63:32] ^ C[6];
        v_init[32*15 +: 32] = t[63:32] ^ C[7];
    end

    // The scheduler is one clock ahead: at count k it reads step k,
    // while mc holds the words of step k-1.
    blake256_msg_sched u_sched (
        .clk  (clk),
        .m    (m_q),
        .step (cnt),
        .mc   (mc)
    );

    blake256_round_step u_round (
        .v      (v),
        .mc     (mc),
        .diag   (!cnt[0]),      // step k-1 is diagonal when k is even
        .v_next (v_next)
    );

    // Finalization: h'[i] = h[i] ^ v[i] ^ v[i+8]
    assign h_final = h_q ^ v[255:0] ^ v[511:256];

    // Control
    always_ff @(posedge clk) begin
        if (!resetn) begin
            busy <= 1'b0;
            cnt  <= '0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            if (accept) begin
                busy <= 1'b1;
                cnt  <= '0;
            end else if (busy) begin
                cnt <= cnt + 5'd1;
                if (cnt == LAST_CNT) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end

    // Data registers, no reset needed
    always_ff @(posedge clk) begin
        if (accept) begin
            m_q <= m;
            h_q <= h;
            v   <= v_init;
        end else if (busy && cnt != '0 && cnt != LAST_CNT) begin
            v <= v_next;
        end

        if (busy && cnt == LAST_CNT)
            h_next <= h_final;
    end

endmodule
