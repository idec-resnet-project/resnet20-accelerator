`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/19 14:42:19
// Design Name: AI Accelerator Core
// Module Name: mac_multiplier_ref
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


module mac_multiplier_ref #(
    parameter integer BITWIDTH = 16,
    parameter integer MULTI_REG = 1
)(
    input wire                          clk,
    input wire                          rst_n,
    input wire                          in_valid,
    input wire                          in_first,
    input wire                          in_last,
    input wire                          in_zero,
    input wire signed [BITWIDTH-1:0]    fmap_in,
    input wire signed [BITWIDTH-1:0]    weight_in,
    input wire signed [BITWIDTH-1:0]    bias_in,

    output wire                         out_valid,
    output wire                         out_first,
    output wire                         out_last,
    output wire signed [BITWIDTH-1:0]   out_bias,
    output wire signed [BITWIDTH*2-1:0] out_product
);

    localparam integer PROD_W = BITWIDTH * 2;

    wire signed [BITWIDTH-1:0] weight_sel = in_zero ? {BITWIDTH{1'b0}} : weight_in;
    wire signed [PROD_W-1:0] product = fmap_in * weight_sel;

    generate
        if(MULTI_REG) begin : g_multi_reg
            reg                       r_valid;
            reg                       r_first;
            reg                       r_last;
            reg signed [BITWIDTH-1:0] r_bias;
            reg signed [PROD_W-1:0]   r_product;

            always @(posedge clk or negedge rst_n) begin
                if(!rst_n) begin
                    r_valid  <= 0;
                    r_first  <= 0;
                    r_last   <= 0;
                    r_bias   <= {BITWIDTH{1'b0}};
                end else begin
                    r_valid <= in_valid;
                    if(in_valid) begin
                        r_first <= in_first;
                        r_last <= in_last;
                        if(in_first) r_bias <= bias_in;
                    end
                end
            end

            always @(posedge clk) begin
                if(!rst_n) r_product <= 0;
                else r_product <= product;
            end

            assign out_valid   = r_valid;
            assign out_first   = r_first;
            assign out_last    = r_last;
            assign out_bias    = r_bias;
            assign out_product = r_product;
        end else begin : no_multi_reg
            assign out_valid   = in_valid;
            assign out_first   = in_first;
            assign out_last    = in_last;
            assign out_bias    = bias_in;
            assign out_product = product;
        end
    endgenerate
endmodule
