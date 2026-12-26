// Sends whole messages of the input stream to the lanes in round-robin order
// (PLAN.md 6.3): message k goes to lane k mod N_LANES. A message is a header beat
// (n_blocks = tdata[95:64]) followed by 4 * n_blocks data beats.
// The lane pointer is not reset between batches; the collector keeps the same order.
// The data path is combinational, only the pointer and the beat count are stored.
module axis_msg_distributor #(
    parameter int N_LANES = 8
) (
    input  logic               clk,
    input  logic               resetn,
    // input stream
    input  logic [127:0]       s_axis_tdata,
    input  logic               s_axis_tvalid,
    output logic               s_axis_tready,
    input  logic               s_axis_tlast,
    // to the lanes: data is shared, valid and ready are per lane
    output logic [127:0]       lane_data,
    output logic               lane_last,
    output logic [N_LANES-1:0] lane_valid,
    input  logic [N_LANES-1:0] lane_ready
);

    localparam int PTR_W = (N_LANES > 1) ? $clog2(N_LANES) : 1;

    logic [PTR_W-1:0] ptr;          // lane of the current message
    logic [33:0]      beats_left;   // data beats still to come, 0 = a header is next
    logic             take;         // a beat is transferred

    assign lane_data     = s_axis_tdata;
    assign lane_last     = s_axis_tlast;
    assign s_axis_tready = resetn && lane_ready[ptr];
    assign take          = s_axis_tvalid && s_axis_tready;

    // Only the selected lane sees valid.
    always_comb begin
        lane_valid      = '0;
        lane_valid[ptr] = resetn && s_axis_tvalid;
    end

    always_ff @(posedge clk) begin
        if (!resetn) begin
            ptr        <= '0;
            beats_left <= '0;
        end else if (take) begin
            if (beats_left == '0) begin
                beats_left <= {s_axis_tdata[95:64], 2'b00};    // 4 beats per block
            end else begin
                beats_left <= beats_left - 34'd1;
                if (beats_left == 34'd1)                       // last beat of the message
                    ptr <= (ptr == PTR_W'(N_LANES - 1)) ? '0 : ptr + 1'b1;
            end
        end
    end

endmodule
