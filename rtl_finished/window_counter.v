`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/19 14:18:28
// Design Name: AI Accelerator Core
// Module Name: window_counter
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


module window_counter #(parameter integer ITER_W = 16)(
    input wire clk,
    input wire rst_n,
    input wire enable,
    input wire [ITER_W-1:0] iter,
    input wire valid_in,

    output wire is_first,
    output wire is_last,
    output wire is_zero
);

    reg [ITER_W-1:0] input_count;
    reg [ITER_W-1:0] iter_last_reg;

    assign is_first = (input_count == {ITER_W{1'b0}});
    assign is_zero = is_first && (iter == {ITER_W{1'b0}});
    assign is_last = is_first ? (iter <= 1) : (input_count == iter_last_reg);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            input_count <= {ITER_W{1'b0}};
            iter_last_reg <= {ITER_W{1'b0}};
        end else begin
            if(!enable) begin
                input_count <= {ITER_W{1'b0}};
            end
            else if(valid_in) begin
                if(is_first) iter_last_reg <= iter - 1'b1;

                if(is_last) input_count <= {ITER_W{1'b0}};
                else        input_count <= input_count + 1'b1;
            end
        end
    end
endmodule
