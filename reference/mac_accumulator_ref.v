`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/20 13:44:23
// Design Name: AI Accelerator Core
// Module Name: mac_accumulator_ref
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


module mac_accumulator_ref #(
    parameter integer BITWIDTH = 16,
    parameter integer FRAC_W = 10,
    parameter integer ACC_W = BITWIDTH * 2 + 2
)(
    input wire                         clk,
    input wire                         rst_n,

    input wire                         in_valid,
    input wire                         in_first,
    input wire                         in_last,
    input wire signed [BITWIDTH-1:0]   in_bias,
    input wire signed [BITWIDTH*2-1:0] in_product,

    output reg                         out_enable,
    output wire signed [ACC_W-1:0]     out_sum 
);

    reg signed [ACC_W-1:0] accumulator;
    wire signed [ACC_W-1:0] bias_ext = {{(ACC_W-BITWIDTH-FRAC_W){in_bias[BITWIDTH-1]}}, in_bias, {FRAC_W{1'b0}}};
    wire signed [ACC_W-1:0] base = in_first ? bias_ext : accumulator;
    wire signed [ACC_W-1:0] total = base + in_product;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            accumulator <= 0;
            out_enable <= 0;
        end else begin
            out_enable <= in_valid && in_last;
            if(in_valid) accumulator <= total;
        end
    end

    assign out_sum = accumulator;
endmodule
