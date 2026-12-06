`timescale 1ns / 1ps

module core #(
    // Bitwidth
    parameter integer BITWIDTH                   = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,

    // Parallelism
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1,
    parameter integer PIPELINE_BOUNDARIES        = 1
)(
    input wire clk,
    input wire nrst,

    // Configuration
    input wire mac_enable,
    input wire [BITWIDTH_MAC_ITERATION-1:0] mac_iteration,
    input wire residual_enable,
    input wire relu_enable,
    input wire pooling_enable,
    input wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    input wire gap_enable,
    input wire [BITWIDTH_GAP_ITERATION-1:0] gap_iteration,

    // Input stream
    input wire in_enable,
    input wire [BITWIDTH-1:0] in_data,
    input wire [BITWIDTH-1:0] kernel_data,
    input wire [BITWIDTH-1:0] bias_data,

    // Output stream
    output wire out_enable,
    output wire [BITWIDTH-1:0] out_data,

    // Residual shortcut
    input wire [BITWIDTH-1:0] residual_data
);

    // synthesis translate_off
    initial begin
        if (PARALLEL_PC != 1 || PARALLEL_PF != 1)
            $fatal(1, "The integrated core supports one lane");
    end
    // synthesis translate_on

    conv_top #(
        .WORD_W                     (BITWIDTH),
        .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
        .PARALLEL_PC                (PARALLEL_PC),
        .PARALLEL_PF                (PARALLEL_PF)
    ) u_conv_top (
        .clk                (clk),
        .nrst               (nrst),

        .mac_enable         (mac_enable),
        .mac_iteration      (mac_iteration),
        .residual_enable    (mac_enable && residual_enable),
        .relu_enable        (relu_enable),
        .pooling_enable     (pooling_enable),
        .pooling_iteration  (pooling_iteration),
        .gap_enable         (gap_enable),
        .gap_iteration      (gap_iteration),

        .in_enable          (in_enable),
        .in_data            (in_data),
        .kernel_data        (kernel_data),
        .bias_data          (bias_data),
        .residual_data      (residual_data),

        .out_enable         (out_enable),
        .out_data           (out_data)
    );

endmodule