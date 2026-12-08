`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/15 10:38:50
// Design Name: AI Accelerator Core
// Module Name: ReLU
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


module relu_ref #(
    parameter integer WORD_W = 16
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     enable,
    input  wire                     valid_in,
    input  wire signed [WORD_W-1:0] data_in,

    output reg                      valid_out,
    output reg  signed [WORD_W-1:0] data_out
);

    // negative -> 0 (only the sign bit is needed)
    wire signed [WORD_W-1:0] relu_data = data_in[WORD_W-1] ? {WORD_W{1'b0}} : data_in;

    // stage 1 : ReLU
    reg                     pending_enable;
    reg signed [WORD_W-1:0] pending_data;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pending_enable <= 1'b0;
            pending_data   <= {WORD_W{1'b0}};
        end else begin
            pending_enable <= enable && valid_in;
            if(enable && valid_in) pending_data <= relu_data;
        end
    end

    // stage 2 : output (pending result first, then bypass)
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            valid_out <= 1'b0;
            data_out  <= {WORD_W{1'b0}};
        end else begin
            valid_out <= pending_enable;
            if(pending_enable) data_out <= pending_data;
            else if(!enable)   data_out <= data_in;        // bypass
        end
    end
endmodule
