// BLAKE-256 G function (PLAN.md 2.2, blake.pdf 2.1.2), purely combinational.
// x and y already hold message word XOR constant.
module blake256_g (
    input  logic [31:0] a,
    input  logic [31:0] b,
    input  logic [31:0] c,
    input  logic [31:0] d,
    input  logic [31:0] x,
    input  logic [31:0] y,
    output logic [31:0] a_o,
    output logic [31:0] b_o,
    output logic [31:0] c_o,
    output logic [31:0] d_o
);

    // _1: values after the first half of G (rotations 16 and 12)
    logic [31:0] a_1, b_1, c_1, d_1;
    // XOR results before rotation
    logic [31:0] da_1, bc_1, da_2, bc_2;

    // Each three-operand sum is one expression, so synthesis can use a ternary adder.
    // Rotation to the right is only a rewiring of bits.
    assign a_1  = a + b + x;
    assign da_1 = d ^ a_1;
    assign d_1  = {da_1[15:0], da_1[31:16]};   // >>> 16
    assign c_1  = c + d_1;
    assign bc_1 = b ^ c_1;
    assign b_1  = {bc_1[11:0], bc_1[31:12]};   // >>> 12

    assign a_o  = a_1 + b_1 + y;
    assign da_2 = d_1 ^ a_o;
    assign d_o  = {da_2[7:0], da_2[31:8]};     // >>> 8
    assign c_o  = c_1 + d_o;
    assign bc_2 = b_1 ^ c_o;
    assign b_o  = {bc_2[6:0], bc_2[31:7]};     // >>> 7

endmodule
