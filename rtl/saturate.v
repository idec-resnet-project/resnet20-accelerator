// 기존 yjw RTL 재사용 (연산 로직 유지).
// signed 포화 연산 (IN_W >= OUT_W)
`timescale 1ns / 1ps

module saturate #(
    parameter integer IN_W = 17,
    parameter integer OUT_W = 16
)(
    input  wire signed [ IN_W-1:0] data_in,
    output wire signed [OUT_W-1:0] data_out
);

    // 16비트 범위: -32768 ~ 32767
    localparam signed [OUT_W-1:0] MIN_VALUE = {1'b1, {(OUT_W-1){1'b0}}};
    localparam signed [OUT_W-1:0] MAX_VALUE = {1'b0, {(OUT_W-1){1'b1}}};

    // 상위 비트의 부호 확장 여부 확인
    wire [IN_W-OUT_W:0] top_bits = data_in[IN_W-1:OUT_W-1];
    wire all_zero = ~|top_bits;
    wire all_one = &top_bits;
    wire in_range = all_zero | all_one;
    wire is_negative = data_in[IN_W-1];

    // 범위 초과 시 최소/최대값 선택
    assign data_out = (in_range) ? data_in[OUT_W-1:0] : (is_negative) ? MIN_VALUE : MAX_VALUE;
endmodule
