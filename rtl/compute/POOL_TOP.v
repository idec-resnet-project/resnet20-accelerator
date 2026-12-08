//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 12:54:19
// Design Name:
// Module Name: pooling_packed
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   Pooling 블록 래퍼 : pooling_unit (maxpool / avgpool) + bypass mux + 출력 레지스터
//
//     data_in ─┬──────────────────────────┐
//              │                          ▼ data_x
//              └─> pooling_unit ──> [mux] ──> (출력 레지스터) ──> data_out
//                                     ▲ data_y
//
//   * 풀링 결과가 유효한 클럭 : 풀링 결과 출력
//   * 그 외 (enable_avg = enable_max = 0 포함) : data_in 을 1 clk 늦춰 통과 (bypass)
//   * 지연 : 윈도우 마지막 입력 -> valid_out 레지스터 2단 (max/avgpool 1 + 출력 1)
//   * bypass 일 때의 valid 는 conv_valid_dcd 가 만들어 줌
//
// Dependencies: pooling_unit, mux
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////
`include "./core_rtl/POOL_EGN.v"
`include "./core_rtl/MUX.v"

`timescale 1ns / 1ps

module pooling_packed #(
    parameter integer WORD_W = 16,              // 데이터 비트폭
    parameter integer ACC_W = WORD_W*2+1,       // avgpool 합계 비트폭
    parameter integer MAX_ITER_CNT = 16,        // max_iter 포트 비트폭
    parameter integer AVG_ITER_CNT = 16         // avg_iter 포트 비트폭
)(
    input wire                          clk,
    input wire                          rst_n,      // active-low 리셋
    input wire                          enable_avg, // 1 : average pooling(GAP) 사용
    input wire                          enable_max, // 1 : max pooling 사용
    input wire                          valid_in,   // 입력 유효 (conv_valid_dcd 에서)
    input wire [MAX_ITER_CNT-1:0]       max_iter,   // max pooling 윈도우 크기
    input wire [AVG_ITER_CNT-1:0]       avg_iter,   // average pooling 윈도우 크기


    input wire signed [WORD_W-1:0]  data_in,        // ReLU 블록 출력


    output reg                     valid_out,
    output reg signed [WORD_W-1:0] data_out
    );

    wire                        valid_out_wire;     // 풀링 결과 유효 (mux 선택 신호로도 사용)
    wire    signed [WORD_W-1:0] data_out_wire;      // mux 출력 (출력 레지스터 입력)
    wire    signed [WORD_W-1:0] data_out_pool;      // 풀링 결과

    // 출력 레지스터 (1단)
    always @ (posedge clk or negedge rst_n)
    begin
        if(!rst_n)
        begin
            valid_out   <= 0;
            data_out    <= 0;
        end

        else
        begin
            valid_out   <= valid_out_wire;
            data_out    <= data_out_wire;
        end
    end

    // maxpool / avgpool
    pooling_unit
    #(
        .WORD_W(WORD_W),
        .ACC_W(ACC_W),
        .MAX_ITER_CNT(MAX_ITER_CNT),
        .AVG_ITER_CNT(AVG_ITER_CNT)
    ) uut_pooling_unit
    (
        .clk(clk),
        .rst_n(rst_n),
        .valid_in(valid_in),
        .enable_avg(enable_avg),
        .enable_max(enable_max),
        .max_iter(max_iter),
        .avg_iter(avg_iter),
        .data_in(data_in),
        .valid_out(valid_out_wire),
        .data_out(data_out_pool)
    );

    // bypass 선택 : data_x = 입력 그대로, data_y = 풀링 결과
    mux #(
        .WORD_W(WORD_W)
    ) uut_mux
    (
        .data_x(data_in),
        .data_y(data_out_pool),
        .enable(valid_out_wire),
        .data_out(data_out_wire)
    );

    endmodule
