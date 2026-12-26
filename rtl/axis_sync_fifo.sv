// Single-clock FIFO with valid/ready on both sides and first-word fall-through
// (PLAN.md 6.3). The memory is a block RAM; its read register is the output stage,
// so the oldest word is already on m_data when m_valid is high.
// Capacity is DEPTH + 1 words: DEPTH in the RAM and one in the output register.
// One word per clock can enter and leave. DEPTH must be at least 2.
module axis_sync_fifo #(
    parameter int DATA_W = 129,
    parameter int DEPTH  = 512
) (
    input  logic              clk,
    input  logic              resetn,
    // write side
    input  logic              s_valid,
    output logic              s_ready,
    input  logic [DATA_W-1:0] s_data,
    // read side
    output logic              m_valid,
    input  logic              m_ready,
    output logic [DATA_W-1:0] m_data
);

    localparam int ADDR_W  = $clog2(DEPTH);
    localparam int COUNT_W = $clog2(DEPTH + 1);

    (* ram_style = "block" *) logic [DATA_W-1:0] mem [DEPTH];

    logic [ADDR_W-1:0]  wr_ptr, rd_ptr;
    logic [COUNT_W-1:0] count;       // words in the RAM, without the output register
    logic               write, read;

    function automatic logic [ADDR_W-1:0] next(input logic [ADDR_W-1:0] ptr);
        return (ptr == ADDR_W'(DEPTH - 1)) ? '0 : ptr + 1'b1;
    endfunction

    assign s_ready = resetn && count != COUNT_W'(DEPTH);
    assign write   = s_valid && s_ready;
    // Refill the output register when it is empty or being emptied.
    assign read    = count != '0 && (!m_valid || m_ready);

    // Control
    always_ff @(posedge clk) begin
        if (!resetn) begin
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            count   <= '0;
            m_valid <= 1'b0;
        end else begin
            if (write) wr_ptr <= next(wr_ptr);
            if (read)  rd_ptr <= next(rd_ptr);
            count <= count + COUNT_W'(write) - COUNT_W'(read);

            if (read)         m_valid <= 1'b1;
            else if (m_ready) m_valid <= 1'b0;
        end
    end

    // RAM and output register, no reset (needed for block RAM inference).
    // A word is never read in the clock that writes it: the pointers are equal only
    // when the RAM is empty (no read) or full (no write).
    always_ff @(posedge clk) begin
        if (write) mem[wr_ptr] <= s_data;
        if (read)  m_data <= mem[rd_ptr];
    end

endmodule
