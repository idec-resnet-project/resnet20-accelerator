// Global Average Pooling 래퍼
`timescale 1ns / 1ps

module gap_jk #(
    parameter integer WORD_W    = 16,
    parameter integer ACC_W     = WORD_W*2+1,
    parameter integer ITER_CNT  = 5,
    parameter integer GAP_ROUND = 0
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     enable,
    input  wire                     valid_in,
    input  wire [ITER_CNT-1:0]      iter,
    input  wire signed [WORD_W-1:0] data_in,

    output wire                      valid_out,
    output wire  signed [WORD_W-1:0] data_out
);

    // 전체 입력 개수 지정 (2의 거듭제곱)
    avgpool_jk #(.WORD_W(WORD_W),.ACC_W(ACC_W),.ITER_CNT(ITER_CNT),.GAP_ROUND(GAP_ROUND)) u_avg (
        .clk(clk),.rst_n(rst_n),.enable(enable),.valid_in(valid_in),.iter(iter),.data_in(data_in),.valid_out(valid_out),.data_out(data_out));
endmodule
