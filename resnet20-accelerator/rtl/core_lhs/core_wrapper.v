// core (team top interface) -> conv_top (core team, feat/core-LHS-1.0.0 rtl_finished)
module core #(
    parameter integer BITWIDTH                   = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1
)(
    input  wire                                  clk,
    input  wire                                  nrst,
    input  wire                                  mac_enable,
    input  wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,
    input  wire                                  residual_enable,
    input  wire                                  relu_enable,
    input  wire                                  pooling_enable,
    input  wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    input  wire                                  gap_enable,
    input  wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,
    input  wire                                  in_enable,
    input  wire [PARALLEL_PC*BITWIDTH-1:0]       in_data,
    input  wire [PARALLEL_PC*BITWIDTH-1:0]       kernel_data,
    input  wire [PARALLEL_PC*BITWIDTH-1:0]       bias_data,
    input  wire [PARALLEL_PC*BITWIDTH-1:0]       residual_data,
    output wire                                  out_enable,
    output wire [BITWIDTH-1:0]                   out_data
);
    conv_top #(
        .WORD_W                     (BITWIDTH),
        .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
        .PARALLEL_PC                (PARALLEL_PC),
        .PARALLEL_PF                (PARALLEL_PF)
    ) u_conv_top (
        .clk(clk), .nrst(nrst),
        .mac_enable(mac_enable), .mac_iteration(mac_iteration),
        .residual_enable(residual_enable), .relu_enable(relu_enable),
        .pooling_enable(pooling_enable), .pooling_iteration(pooling_iteration),
        .gap_enable(gap_enable), .gap_iteration(gap_iteration),
        .in_enable(in_enable), .in_data(in_data), .kernel_data(kernel_data),
        .bias_data(bias_data), .residual_data(residual_data),
        .out_enable(out_enable), .out_data(out_data)
    );
endmodule
