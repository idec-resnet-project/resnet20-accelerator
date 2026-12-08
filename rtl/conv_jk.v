// MAC 기반 CONV 래퍼
`timescale 1ns / 1ps

module conv_jk #(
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

    output wire valid_out,
    output wire signed [BITWIDTH-1:0] data_out
);

    // 주소 생성 및 line buffer는 외부에서 처리
    mac #(.BITWIDTH(BITWIDTH),.ITER_W(ITER_W),.FRAC_W(FRAC_W),.ACC_W(ACC_W),.MULTI_REG(MULTI_REG)) u_mac (
        .clk(clk),.rst_n(rst_n),.enable(enable),.valid_in(valid_in),.iter(iter),
        .fmap_in(fmap_in),.weight_in(weight_in),.bias_in(bias_in),.valid_out(valid_out),.data_out(data_out));
endmodule
