// One half-round of BLAKE-256 (PLAN.md 6.3): four G functions in parallel, combinational.
// diag = 0: column step, diag = 1: diagonal step.
// Word i of v and mc is at [32*i +: 32]; mc words 2i and 2i+1 are x and y of G unit i.
module blake256_round_step (
    input  logic [511:0] v,
    input  logic [255:0] mc,
    input  logic         diag,
    output logic [511:0] v_next
);

    // Outputs of the four G units, indexed by unit number
    logic [31:0] a_res [4];
    logic [31:0] b_res [4];
    logic [31:0] c_res [4];
    logic [31:0] d_res [4];

    for (genvar i = 0; i < 4; i++) begin : g_unit
        // State words read by unit i. Word a is v[i] in both steps.
        localparam int B_COL  = 4 + i;
        localparam int C_COL  = 8 + i;
        localparam int D_COL  = 12 + i;
        localparam int B_DIAG = 4 + (i + 1) % 4;
        localparam int C_DIAG = 8 + (i + 2) % 4;
        localparam int D_DIAG = 12 + (i + 3) % 4;

        blake256_g u_g (
            .a   (v[32*i +: 32]),
            .b   (diag ? v[32*B_DIAG +: 32] : v[32*B_COL +: 32]),
            .c   (diag ? v[32*C_DIAG +: 32] : v[32*C_COL +: 32]),
            .d   (diag ? v[32*D_DIAG +: 32] : v[32*D_COL +: 32]),
            .x   (mc[32*(2*i) +: 32]),
            .y   (mc[32*(2*i+1) +: 32]),
            .a_o (a_res[i]),
            .b_o (b_res[i]),
            .c_o (c_res[i]),
            .d_o (d_res[i])
        );

        // Return results to the positions they were read from: in a diagonal step,
        // state word 4+i was read by unit (i+3)%4, 8+i by (i+2)%4, 12+i by (i+1)%4.
        assign v_next[32*i      +: 32] = a_res[i];
        assign v_next[32*B_COL  +: 32] = diag ? b_res[(i + 3) % 4] : b_res[i];
        assign v_next[32*C_COL  +: 32] = diag ? c_res[(i + 2) % 4] : c_res[i];
        assign v_next[32*D_COL  +: 32] = diag ? d_res[(i + 1) % 4] : d_res[i];
    end

endmodule
