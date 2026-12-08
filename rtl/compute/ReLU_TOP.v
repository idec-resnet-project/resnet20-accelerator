`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 12:16:12
// Design Name:
// Module Name: ReLU_packed
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   ReLU 블록 래퍼 : ReLU (음수 -> 0) + bypass mux + 출력 레지스터
//
//     data_in ─┬─────────────────┐
//              │                 ▼ data_x
//              └─> ReLU ──> [mux] ──> (출력 레지스터) ──> data_out
//                  (2단)        ▲ data_y
//
//   * ReLU 결과가 유효한 클럭 : ReLU 결과 출력
//   * 그 외 (enable = 0 포함)  : data_in 을 1 clk 늦춰 통과 (bypass)
//   * 지연 : valid_in -> valid_out 레지스터 3단 (ReLU 2 + 출력 1)
//   * bypass 일 때의 valid 는 conv_valid_dcd 가 만들어 줌
//
// Dependencies: ReLU, mux
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////
`include "./core_rtl/ReLU.v"
`include "./core_rtl/MUX.v"

module ReLU_packed#(
parameter integer WORD_W = 16                   // 데이터 비트폭
)
(
    input  wire                     clk,
    input  wire                     rst_n,      // active-low 리셋
    input  wire                     enable,     // 1 : ReLU 적용, 0 : bypass
    input  wire                     valid_in,   // 입력 유효 (conv_valid_dcd 에서)
    input  wire signed [WORD_W-1:0] data_in,    // residual 블록 출력

    output reg                     valid_out,
    output reg signed [WORD_W-1:0] data_out
    );

    wire              valid_relu;               // ReLU 결과 유효 (mux 선택 신호로도 사용)
    wire signed [WORD_W-1:0] relu_out;          // ReLU 결과
    wire signed [WORD_W-1:0] data_out_wire;     // mux 출력 (출력 레지스터 입력)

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
            valid_out   <= valid_relu;
            data_out    <= data_out_wire;
        end

    end
    //assign valid_out = valid_relu;

    // bypass 선택 : data_x = 입력 그대로, data_y = ReLU 결과
    mux
    #(
    .WORD_W(WORD_W)
    )uut_mux
    (
    .data_x(data_in),
    .data_y(relu_out),
    .enable(valid_relu),
    .data_out(data_out_wire)
    );

    // 음수 -> 0
    ReLU
    #(
    .WORD_W(WORD_W)
    ) uut_ReLU
    (
    .clk(clk),
    .rst_n(rst_n),
    .enable(enable),
    .valid_in(valid_in),
    .data_in(data_in),
    .valid_out(valid_relu),     // ReLU 결과 valid -> mux 선택 + 출력 레지스터의 valid_out
    .data_out(relu_out)
    );

endmodule
