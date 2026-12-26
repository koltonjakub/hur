`timescale 1ns / 1ps

// Top of the BLAKE-256 accelerator (PLAN.md 6.3): AXI4-Stream in, AXI4-Stream out.
// Structure only: distributor, N_LANES hashing lanes, digest collector.
// Plain Verilog, so that the block design can use it as a module reference.
module blake256_stream_wrapper #(
    parameter N_LANES         = 8,      // 1, 2, 4 or 8
    parameter LANE_FIFO_DEPTH = 512
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axis:m_axis, ASSOCIATED_RESET resetn" *)
    input  wire         clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 resetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire         resetn,

    // Headers and padded blocks, from the DMA (MM2S)
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TDATA" *)
    input  wire [127:0] s_axis_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TKEEP" *)
    input  wire [15:0]  s_axis_tkeep,     // not used: every beat is full
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TVALID" *)
    input  wire         s_axis_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TREADY" *)
    output wire         s_axis_tready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TLAST" *)
    input  wire         s_axis_tlast,

    // Digests, to the DMA (S2MM)
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TDATA" *)
    output wire [127:0] m_axis_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TKEEP" *)
    output wire [15:0]  m_axis_tkeep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TVALID" *)
    output wire         m_axis_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TREADY" *)
    input  wire         m_axis_tready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TLAST" *)
    output wire         m_axis_tlast
);

    wire [127:0]           lane_data;
    wire                   lane_data_last;
    wire [N_LANES-1:0]     lane_valid, lane_ready;
    wire [N_LANES-1:0]     digest_valid, digest_ready, digest_last;
    wire [256*N_LANES-1:0] digest;

    axis_msg_distributor #(.N_LANES(N_LANES)) u_distributor (
        .clk           (clk),
        .resetn        (resetn),
        .s_axis_tdata  (s_axis_tdata),
        .s_axis_tvalid (s_axis_tvalid),
        .s_axis_tready (s_axis_tready),
        .s_axis_tlast  (s_axis_tlast),
        .lane_data     (lane_data),
        .lane_last     (lane_data_last),
        .lane_valid    (lane_valid),
        .lane_ready    (lane_ready)
    );

    genvar i;
    generate
        for (i = 0; i < N_LANES; i = i + 1) begin : g_lane
            blake256_lane #(.FIFO_DEPTH(LANE_FIFO_DEPTH)) u_lane (
                .clk          (clk),
                .resetn       (resetn),
                .s_valid      (lane_valid[i]),
                .s_ready      (lane_ready[i]),
                .s_data       (lane_data),
                .s_last       (lane_data_last),
                .digest_valid (digest_valid[i]),
                .digest_ready (digest_ready[i]),
                .digest       (digest[256*i +: 256]),
                .digest_last  (digest_last[i])
            );
        end
    endgenerate

    axis_digest_collector #(.N_LANES(N_LANES)) u_collector (
        .clk           (clk),
        .resetn        (resetn),
        .lane_valid    (digest_valid),
        .lane_ready    (digest_ready),
        .lane_digest   (digest),
        .lane_last     (digest_last),
        .m_axis_tdata  (m_axis_tdata),
        .m_axis_tkeep  (m_axis_tkeep),
        .m_axis_tvalid (m_axis_tvalid),
        .m_axis_tready (m_axis_tready),
        .m_axis_tlast  (m_axis_tlast)
    );

endmodule
