// Message schedule of one half-round (PLAN.md 6.3, blake.pdf 2.1.2).
// step = 0..27: round = step/2, even steps are column steps, odd steps diagonal steps.
// mc words 2i and 2i+1 are x and y of G unit i. mc is registered: valid one clock after step.
module blake256_msg_sched
    import blake256_pkg::*;
(
    input  logic         clk,
    input  logic [511:0] m,
    input  logic [4:0]   step,
    output logic [255:0] mc
);

    logic [3:0]   rnd;      // round number 0..13
    logic [3:0]   perm;     // rnd mod 10, selects the row of SIGMA
    logic [255:0] mc_next;

    // rnd and perm are computed inside this block on purpose. As separate assigns, xsim did
    // not re-run the block when only perm changed (step 30 -> 0 with the same m), and
    // mc kept stale words when a lane got the same block twice in a row.
    always_comb begin
        rnd  = step[4:1];
        perm = (rnd >= 4'd10) ? rnd - 4'd10 : rnd;

        for (int i = 0; i < 4; i++) begin
            logic [3:0] p;          // position in the permutation: 2i, plus 8 in diagonal steps
            logic [3:0] ix, iy;     // indices of the two message words of G unit i

            p  = {step[0], 2'(i), 1'b0};
            ix = SIGMA[perm][p];
            iy = SIGMA[perm][p + 4'd1];

            // The constants are crossed: each message word takes the other word's constant.
            mc_next[32*(2*i)   +: 32] = m[32*ix +: 32] ^ C[iy];
            mc_next[32*(2*i+1) +: 32] = m[32*iy +: 32] ^ C[ix];
        end
    end

    // Data register, no reset needed (PLAN.md 6.1).
    always_ff @(posedge clk)
        mc <= mc_next;

endmodule
