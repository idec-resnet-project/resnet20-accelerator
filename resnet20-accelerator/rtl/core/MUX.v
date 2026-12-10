`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 12:16:12
// Design Name:
// Module Name: mux
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   2:1 멀티플렉서 (조합 회로, 클럭 없음)
//     enable = 1 -> data_y 선택 (보통 "연산 결과")
//     enable = 0 -> data_x 선택 (보통 "입력 그대로 = bypass")
//   각 *_packed 모듈에서 "블록이 꺼져 있으면 입력을 그대로 통과" 시키는 용도로 사용
//
// Dependencies:
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////


module mux

#(
parameter integer WORD_W = 16               // 데이터 비트폭
)
(

    input  wire [WORD_W-1:0] data_x,        // enable = 0 일 때 출력 (bypass 경로)
    input  wire [WORD_W-1:0] data_y,        // enable = 1 일 때 출력 (연산 결과 경로)
    input  wire              enable,        // 선택 신호
    output wire [WORD_W-1:0] data_out
    );

    assign data_out = (enable) ? data_y : data_x;

endmodule
