`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/20 16:46:53
// Design Name: AI Accelerator Core
// Module Name: mac_ref
// Project Name: MAC
// Target Devices: Zed Board
// Tool Versions: Vivado 2022.2
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module mac_ref #(
    parameter integer BITWIDTH = 16,
    parameter integer ITER_W = 16,
    parameter integer FRAC_W = 10,
    parameter integer ACC_W  = BITWIDTH * 2 + 2,
    parameter integer MULTI_REG = 1
)(
    input wire clk,
    input wire rst_n,
    input wire enable,
    input wire valid_in,
    input wire [ITER_W-1:0] iter,
    input wire signed [BITWIDTH-1:0] fmap_in,
    input wire signed [BITWIDTH-1:0] weight_in,
    input wire signed [BITWIDTH-1:0] bias_in,
    
    output reg valid_out,
    output reg signed [BITWIDTH-1:0] data_out
);

    wire is_first, is_last, is_zero;

    window_counter_ref #(
        .ITER_W(ITER_W)
    ) u_window_counter(
        .clk(clk),
        .rst_n(rst_n),
        .enable(enable),
        .valid_in(valid_in),
        .iter(iter),
        .is_first(is_first),
        .is_last(is_last),
        .is_zero(is_zero)
    );

    wire                         m_valid;
    wire                         m_first;
    wire                         m_last;
    wire signed [BITWIDTH-1:0]   m_bias;
    wire signed [BITWIDTH*2-1:0] m_product;

    mac_multiplier_ref #(
        .BITWIDTH(BITWIDTH),
        .MULTI_REG(MULTI_REG)
    ) u_mac_multiplier(
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(enable && valid_in),
        .in_first(is_first),
        .in_last(is_last),
        .in_zero(is_zero),
        .fmap_in(fmap_in),
        .weight_in(weight_in),
        .bias_in(bias_in),

        .out_valid(m_valid),
        .out_first(m_first),
        .out_last(m_last),
        .out_bias(m_bias),
        .out_product(m_product)
    );

    wire                       pending_enable;
    wire signed [ACC_W-1:0]    pending_sum;

    mac_accumulator_ref #(
        .BITWIDTH(BITWIDTH),
        .FRAC_W (FRAC_W),
        .ACC_W(ACC_W)
    ) u_mac_accumulator(
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(m_valid),
        .in_first(m_first),
        .in_last(m_last),
        .in_bias(m_bias),
        .in_product(m_product),

        .out_enable(pending_enable),
        .out_sum(pending_sum) 
    );

    wire signed [BITWIDTH-1:0] result;

    requantize_ref #(
        .IN_W   (ACC_W),
        .FRAC_W (FRAC_W),
        .OUT_W  (BITWIDTH)
    ) u_requantize (
        .data_in  (pending_sum),
        .data_out (result)
    );

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            valid_out <= 0;
            data_out <= 0;
        end else begin
            valid_out <= pending_enable;
            if(pending_enable) data_out <= result;
            else if(!enable) data_out <= fmap_in;
        end
    end
endmodule
