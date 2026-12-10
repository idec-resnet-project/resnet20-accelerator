`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: pooling_unit
// Description:
//   풀링 연산 코어 : avgpool(GAP) 과 maxpool 을 같은 입력에 나란히 붙이고 결과 하나를 고름
//
//     data_in ─┬─> avgpool (enable_avg) ──┐ data_x
//              │                          ├─[mux]──> data_out
//              └─> maxpool (enable_max) ──┘ data_y
//
//   * 보통 enable_avg / enable_max 중 하나만 켜서 사용
//   * valid_out = avg 결과 유효 || max 결과 유효
//   * 데이터 선택 : max 만 유효한 클럭 -> max 결과, 그 외 -> avg 결과
//                   (둘 다 켜져서 같은 클럭에 유효하면 avg 결과가 나감)
//   * 조합 출력 (레지스터는 avgpool / maxpool 내부와 pooling_packed 에 있음)
//////////////////////////////////////////////////////////////////////////////////
`include "POOL_AVG.v"
`include "POOL_MAX.v"
`include "MUX.v"

module pooling_unit #(
    parameter integer WORD_W = 16,              // 데이터 비트폭
    parameter integer ACC_W = WORD_W*2+1,       // avgpool 합계 비트폭
    parameter integer MAX_ITER_CNT = 5,         // max_iter 포트 비트폭
    parameter integer AVG_ITER_CNT = 5          // avg_iter 포트 비트폭
)(
    input wire clk,
    input wire rst_n,                           // active-low 리셋
    input wire valid_in,                        // 입력 유효
    input wire enable_avg,                      // 1 : average pooling(GAP) 사용
    input wire enable_max,                      // 1 : max pooling 사용
    input wire [MAX_ITER_CNT-1:0] max_iter,     // max pooling 윈도우 크기
    input wire [AVG_ITER_CNT-1:0] avg_iter,     // average pooling 윈도우 크기

    input wire signed [WORD_W-1:0] data_in,


    output wire                     valid_out,  // 풀링 결과 유효
    output wire signed [WORD_W-1:0] data_out    // 풀링 결과
    );

    wire    valid_out_packed;                   // mux 선택 : 1 -> max 결과, 0 -> avg 결과
    wire    valid_out_avg;
    wire    valid_out_max;
    wire    signed [WORD_W-1:0] data_out_avg;
    wire    signed [WORD_W-1:0] data_out_max;


    assign  valid_out        = valid_out_avg || valid_out_max;
    assign  valid_out_packed = ~valid_out_avg && valid_out_max;     // max 만 유효할 때 max 선택

    // Average Pooling (GAP)
    avgpool #(
        .WORD_W(WORD_W),
        .ACC_W(ACC_W),
        .ITER_CNT(AVG_ITER_CNT)
    ) uut_avgpool (
        .clk(clk),
        .rst_n(rst_n),
        .enable(enable_avg),
        .valid_in(valid_in),
        .iter(avg_iter),
        .data_in(data_in),
        .valid_out(valid_out_avg),
        .data_out(data_out_avg)
    );

    // Max Pooling
    maxpool #(
        .WORD_W(WORD_W),
        .ACC_W(ACC_W),
        .ITER_CNT(MAX_ITER_CNT)
    ) uut_maxpool (
        .clk(clk),
        .rst_n(rst_n),
        .enable(enable_max),
        .valid_in(valid_in),
        .iter(max_iter),
        .data_in(data_in),
        .valid_out(valid_out_max),
        .data_out(data_out_max)
    );

    // 결과 선택 : data_x = avg, data_y = max
    mux
    #(
        .WORD_W(WORD_W)
    ) uut_mux
    (
        .data_x(data_out_avg),
        .data_y(data_out_max),
        .enable(valid_out_packed),
        .data_out(data_out)
    );

    endmodule
