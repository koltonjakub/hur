// Reads the lane digests in round-robin order and sends each as two stream beats
// (PLAN.md 4.2 and 6.3): beat 0 = h0..h3, beat 1 = h4..h7, every word byte-swapped,
// so that memory holds the standard digest byte string. TLAST is set on beat 1 of a
// digest marked last. Lane order and starting lane are those of the distributor, and
// the pointer is not reset between batches.
// The lane holds its digest until it is acknowledged, so no data is stored here.
module axis_digest_collector
    import blake256_pkg::*;
#(
    parameter int N_LANES = 8
) (
    input  logic                   clk,
    input  logic                   resetn,
    // from the lanes: digest of lane i at [256*i +: 256]
    input  logic [N_LANES-1:0]     lane_valid,
    output logic [N_LANES-1:0]     lane_ready,
    input  logic [256*N_LANES-1:0] lane_digest,
    input  logic [N_LANES-1:0]     lane_last,
    // output stream
    output logic [127:0]           m_axis_tdata,
    output logic [15:0]            m_axis_tkeep,
    output logic                   m_axis_tvalid,
    input  logic                   m_axis_tready,
    output logic                   m_axis_tlast
);

    localparam int PTR_W = (N_LANES > 1) ? $clog2(N_LANES) : 1;

    logic [PTR_W-1:0] ptr;          // lane whose digest is next
    logic             second;       // 0: beat h0..h3, 1: beat h4..h7
    logic [127:0]     half;         // the four words of the current beat
    logic             take;         // a beat is transferred

    assign half = lane_digest[256*ptr + 128*second +: 128];

    always_comb
        for (int j = 0; j < 4; j++)
            m_axis_tdata[32*j +: 32] = bswap32(half[32*j +: 32]);

    assign m_axis_tkeep  = 16'hFFFF;
    assign m_axis_tvalid = resetn && lane_valid[ptr];
    assign m_axis_tlast  = second && lane_last[ptr];
    assign take          = m_axis_tvalid && m_axis_tready;

    // The digest is acknowledged together with its second beat.
    always_comb begin
        lane_ready      = '0;
        lane_ready[ptr] = take && second;
    end

    always_ff @(posedge clk) begin
        if (!resetn) begin
            ptr    <= '0;
            second <= 1'b0;
        end else if (take) begin
            second <= !second;
            if (second)
                ptr <= (ptr == PTR_W'(N_LANES - 1)) ? '0 : ptr + 1'b1;
        end
    end

endmodule
