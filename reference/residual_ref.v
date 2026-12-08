`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/15 13:56:49
// Design Name: AI Accelerator Core
// Module Name: residual_ref
// Project Name: AI Accelerator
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


module residual_ref #(parameter integer BITWIDTH = 16)(
    input wire                       clk,
    input wire                       rst_n,
    input wire                       enable,
    input wire                       valid_in,
    input wire signed [BITWIDTH-1:0] data_in,
    input wire signed [BITWIDTH-1:0] data_skip,

    output reg                       valid_out,
    output reg signed [BITWIDTH-1:0] data_out
);

    wire signed [BITWIDTH:0] sat_in = data_in + data_skip;
    wire signed [BITWIDTH-1:0] sat_out;

    saturate_ref #(
        .IN_W(BITWIDTH+1),
        .OUT_W(BITWIDTH)
    ) u_sat_res(
        .data_in(sat_in),
        .data_out(sat_out)
    );

    reg pending_enable;
    reg signed [BITWIDTH-1:0] pending_data;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pending_enable <= 0;
            pending_data <= 0;
        end else begin
            pending_enable <= enable && valid_in;
            if(enable && valid_in) pending_data <= sat_out;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            valid_out <= 0;
            data_out  <= 0;
        end else begin
            valid_out <= pending_enable;
            if(pending_enable) data_out <= pending_data;
            else if(!enable)   data_out <= data_in; 
        end
    end
endmodule