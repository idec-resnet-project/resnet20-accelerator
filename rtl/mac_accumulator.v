// 기존 yjw RTL 재사용 (연산 로직 유지).
// 곱 누적 및 bias 스케일 정렬 (누적 폭 초과 시 wraparound)
`timescale 1ns / 1ps

module mac_accumulator #(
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
    // bias를 FRAC_W만큼 시프트 및 부호 확장
    wire signed [ACC_W-1:0] bias_ext = {{(ACC_W-BITWIDTH-FRAC_W){in_bias[BITWIDTH-1]}}, in_bias, {FRAC_W{1'b0}}};
    // 첫 tap은 bias부터 누적
    wire signed [ACC_W-1:0] base = in_first ? bias_ext : accumulator;
    wire signed [ACC_W-1:0] total = base + in_product;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            accumulator <= 0;
            out_enable <= 0;
        end else begin
            // 마지막 tap 누적 후 valid 생성
            out_enable <= in_valid && in_last;
            if(in_valid) accumulator <= total;
        end
    end

    assign out_sum = accumulator;
endmodule
