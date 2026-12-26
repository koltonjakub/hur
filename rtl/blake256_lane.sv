// One hashing lane (PLAN.md 6.3): hashes a sequence of messages, one block at a time.
// stream -> FIFO -> block assembler -> compression core -> digest register.
// This module holds the chaining control: which chain value a block starts from and
// when h_next is a finished digest.
module blake256_lane
    import blake256_pkg::*;
#(
    parameter int FIFO_DEPTH = 512
) (
    input  logic         clk,
    input  logic         resetn,
    // input stream: header and data beats, s_last on the last beat of a batch
    input  logic         s_valid,
    output logic         s_ready,
    input  logic [127:0] s_data,
    input  logic         s_last,
    // one digest per message
    output logic         digest_valid,
    input  logic         digest_ready,
    output logic [255:0] digest,        // word h_i at [32*i +: 32]
    output logic         digest_last    // digest of the last message of the batch
);

    // FIFO output
    logic         f_valid, f_ready, f_last;
    logic [127:0] f_data;
    // assembler
    logic         msg_start;
    logic [63:0]  len_bits;
    logic         block_valid, block_ready, block_first, block_final, batch_last;
    logic [511:0] block;
    // counter and core
    logic [63:0]  t;
    logic         core_valid, core_ready, done;
    logic [255:0] core_h, h_next;
    logic         start;                // the core accepts a block in this clock

    // chaining control
    logic         final_q, last_q;      // flags of the block in the core
    logic         pending;              // a digest in h_next waits for the digest register
    logic         finished;             // h_next holds a digest that has to be moved
    logic         out_free;             // the digest register can be written
    logic         hold_off;             // h_next must be kept: start no block

    assign finished = pending || (done && final_q);
    assign out_free = !digest_valid || digest_ready;
    // Includes the clock of done itself: the core is idle then and could already
    // accept a block, which would overwrite final_q and last_q.
    assign hold_off = finished && !out_free;

    assign core_valid  = block_valid && !hold_off;
    assign block_ready = core_ready && !hold_off;
    assign start       = core_valid && core_ready;
    // The first block of a message starts from IV, later ones continue the chain.
    assign core_h      = block_first ? IV : h_next;

    axis_sync_fifo #(.DATA_W(129), .DEPTH(FIFO_DEPTH)) u_fifo (
        .clk     (clk),
        .resetn  (resetn),
        .s_valid (s_valid),
        .s_ready (s_ready),
        .s_data  ({s_last, s_data}),
        .m_valid (f_valid),
        .m_ready (f_ready),
        .m_data  ({f_last, f_data})
    );

    blake256_block_assembler u_assembler (
        .clk         (clk),
        .resetn      (resetn),
        .s_valid     (f_valid),
        .s_ready     (f_ready),
        .s_data      (f_data),
        .s_last      (f_last),
        .msg_start   (msg_start),
        .len_bits    (len_bits),
        .block_valid (block_valid),
        .block_ready (block_ready),
        .block       (block),
        .block_first (block_first),
        .block_final (block_final),
        .batch_last  (batch_last)
    );

    blake256_counter_gen u_counter (
        .clk       (clk),
        .msg_start (msg_start),
        .len_bits  (len_bits),
        .advance   (start),     // the core takes t at this same edge
        .t         (t)
    );

    blake256_compress u_core (
        .clk         (clk),
        .resetn      (resetn),
        .start_valid (core_valid),
        .start_ready (core_ready),
        .h           (core_h),
        .m           (block),
        .t           (t),
        .done        (done),
        .h_next      (h_next)
    );

    // Control
    always_ff @(posedge clk) begin
        if (!resetn) begin
            pending      <= 1'b0;
            digest_valid <= 1'b0;
        end else begin
            pending <= hold_off;
            if (finished && out_free)
                digest_valid <= 1'b1;
            else if (digest_ready)
                digest_valid <= 1'b0;
        end
    end

    // Data registers, no reset needed
    always_ff @(posedge clk) begin
        if (start) begin
            final_q <= block_final;
            last_q  <= batch_last;
        end
        if (finished && out_free) begin
            digest      <= h_next;
            digest_last <= last_q;
        end
    end

endmodule
