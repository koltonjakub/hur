// Block counter t of BLAKE-256 (PLAN.md 2.3 and 6.3, blake.pdf 2.1.3).
// msg_start loads the message length in bits; t then belongs to the first block.
// advance moves on to the next block. t counts the message bits hashed up to and
// including the current block, and is 0 for a block that holds only padding.
// Both registers are data loaded by msg_start, so there is no reset.
module blake256_counter_gen (
    input  logic        clk,
    input  logic        msg_start,
    input  logic [63:0] len_bits,
    input  logic        advance,
    output logic [63:0] t
);

    localparam logic [63:0] BLOCK_BITS = 64'd512;

    logic [63:0] remaining;   // message bits not yet covered by earlier blocks
    logic [63:0] base;        // bits covered by earlier blocks

    always_comb begin
        if (remaining == '0)
            t = '0;                     // only padding left
        else if (remaining >= BLOCK_BITS)
            t = base + BLOCK_BITS;      // block full of message bits
        else
            t = base + remaining;       // last block with message bits
    end

    // msg_start has priority over advance.
    always_ff @(posedge clk) begin
        if (msg_start) begin
            remaining <= len_bits;
            base      <= '0;
        end else if (advance) begin
            remaining <= (remaining >= BLOCK_BITS) ? remaining - BLOCK_BITS : '0;
            base      <= base + BLOCK_BITS;
        end
    end

endmodule
