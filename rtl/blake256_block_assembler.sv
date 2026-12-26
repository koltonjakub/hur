// Turns the input stream of one lane into 512-bit blocks (PLAN.md 4 and 6.3).
// A message is one header beat followed by four beats per padded block:
//   header: len_bits = s_data[63:0], n_blocks = s_data[95:64] (>= 1), not byte-swapped
//   data:   beat k gives m[4k+j] = bswap32(s_data[32*j +: 32])
// s_last marks the last beat of a batch.
module blake256_block_assembler
    import blake256_pkg::*;
(
    input  logic         clk,
    input  logic         resetn,
    // input stream
    input  logic         s_valid,
    output logic         s_ready,
    input  logic [127:0] s_data,
    input  logic         s_last,
    // start of a message, for the block counter
    output logic         msg_start,     // one-clock pulse, with the header beat
    output logic [63:0]  len_bits,      // valid while msg_start is high
    // assembled block
    output logic         block_valid,
    input  logic         block_ready,
    output logic [511:0] block,         // word i at [32*i +: 32]
    output logic         block_first,   // first block of its message
    output logic         block_final,   // last block of its message
    output logic         batch_last     // last block of the batch
);

    typedef enum logic [1:0] {HEADER, COLLECT, OFFER} state_t;

    state_t       state;
    logic [1:0]   beat;          // data beats of the current block received so far
    logic [31:0]  blocks_left;   // blocks of the message not yet handed over
    logic [127:0] swapped;       // data beat as four big-endian words
    logic         take;          // a beat is transferred

    // Nothing is accepted while a block waits, or during reset.
    assign s_ready     = resetn && state != OFFER;
    assign take        = s_valid && s_ready;
    assign block_valid = state == OFFER;
    assign block_final = blocks_left == 32'd1;

    assign msg_start = take && state == HEADER;
    // Header beat: message length in bits. Meaningful only while msg_start is high,
    // in data beats the same wires carry message bytes.
    assign len_bits  = s_data[63:0];

    always_comb
        for (int j = 0; j < 4; j++)
            swapped[32*j +: 32] = bswap32(s_data[32*j +: 32]);

    // Control
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state <= HEADER;
            beat  <= '0;
        end else begin
            case (state)
                HEADER:
                    if (take) begin
                        state <= COLLECT;
                        beat  <= '0;
                    end
                COLLECT:
                    if (take) begin
                        beat <= beat + 2'd1;       // wraps to 0 after the fourth beat
                        if (beat == 2'd3)
                            state <= OFFER;
                    end
                OFFER:
                    if (block_ready)
                        state <= block_final ? HEADER : COLLECT;
                default:
                    state <= HEADER;
            endcase
        end
    end

    // Data registers, no reset needed
    always_ff @(posedge clk) begin
        if (msg_start) begin
            // s_data is the header beat here: n_blocks = padded blocks of this
            // message, computed by the PS. It tells which block is the last.
            blocks_left <= s_data[95:64];
            block_first <= 1'b1;
        end else if (block_valid && block_ready) begin
            blocks_left <= blocks_left - 32'd1;
            block_first <= 1'b0;
        end

        // Shift in from the top: after four beats, beat 0 holds words 0..3.
        if (take && state == COLLECT) begin
            block      <= {swapped, block[511:128]};
            batch_last <= s_last;
        end
    end

endmodule
