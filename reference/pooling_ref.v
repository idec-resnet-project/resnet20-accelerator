`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/16 18:50:13
// Design Name: AI Accelerator Core
// Module Name: pooling_ref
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


module pooling_ref #(
    parameter integer WORD_W   = 16,
    parameter integer ACC_W    = WORD_W*2+1,
    parameter integer ITER_CNT = 5
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     enable,
    input  wire                     valid_in,
    input  wire [ITER_CNT-1:0]      iter,
    input  wire signed [WORD_W-1:0] data_in,

    output reg                      valid_out,
    output reg  signed [WORD_W-1:0] data_out
);

    //=======================================================================
    // window counter (size latched on the first input)
    //=======================================================================
    reg  [ITER_CNT-1:0] count;
    reg  [ITER_CNT-1:0] last_reg;

    wire take     = enable && valid_in;
    wire is_first = (count == {ITER_CNT{1'b0}});
    wire is_last  = is_first ? (iter <= 1) : (count == last_reg);

    //=======================================================================
    // maximum
    //=======================================================================
    reg  signed [WORD_W-1:0] maximum;
    wire signed [WORD_W-1:0] next_maximum = (is_first || (data_in > maximum)) ? data_in : maximum;

    reg                      pending_enable;
    reg  signed [WORD_W-1:0] pending_data;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            count          <= {ITER_CNT{1'b0}};
            last_reg       <= {ITER_CNT{1'b0}};
            maximum        <= {WORD_W{1'b0}};
            pending_enable <= 1'b0;
            pending_data   <= {WORD_W{1'b0}};
        end else begin
            pending_enable <= take && is_last;

            if (take) begin
                if (is_first) last_reg <= iter - 1'b1;

                if (is_last) begin
                    count        <= {ITER_CNT{1'b0}};
                    pending_data <= next_maximum;
                end else begin
                    count   <= count + 1'b1;
                    maximum <= next_maximum;
                end
            end else if (valid_in) begin
                // input while disabled (another mode) : drop an unfinished window
                count <= {ITER_CNT{1'b0}};
            end
        end
    end

    //=======================================================================
    // output stage
    //=======================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_out <= 1'b0;
            data_out  <= {WORD_W{1'b0}};
        end else begin
            valid_out <= pending_enable;
            if (pending_enable) data_out <= pending_data; 
            else if (!enable)   data_out <= data_in;
        end
    end

endmodule
