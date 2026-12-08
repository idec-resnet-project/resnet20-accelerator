`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/15 10:38:50
// Design Name: AI Accelerator Core
// Module Name: ReLU
// Project Name: AI Accelerator
// Target Devices: Zed Board
// Tool Versions: Vivado 2022.2
// Description:
//   ReLU 활성화 함수 :  data_out = (data_in < 0) ? 0 : data_in
//   부호 비트(MSB)만 보고 음수면 0 으로 만든다.
//
//   [파이프라인] 2단
//     Stage 1 : ReLU 계산 결과를 pending_data 에 저장
//     Stage 2 : 출력 (enable = 0 이면 data_in 을 그대로 내보냄 = bypass)
//     => valid_in 후 2 clk 뒤에 valid_out
//
// Dependencies:
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////


module ReLU #(
    parameter integer WORD_W = 16               // 데이터 비트폭
)(
    input  wire                     clk,
    input  wire                     rst_n,      // active-low, 비동기 리셋
    input  wire                     enable,     // 1 : ReLU 적용, 0 : bypass
    input  wire                     valid_in,   // 입력 유효
    input  wire signed [WORD_W-1:0] data_in,

    output reg                      valid_out,  // 결과 유효
    output reg  signed [WORD_W-1:0] data_out
);

    // negative -> 0 (only the sign bit is needed)
    wire signed [WORD_W-1:0] relu_data = data_in[WORD_W-1] ? {WORD_W{1'b0}} : data_in;

    // stage 1 : ReLU
    reg                     pending_enable;     // Stage 1 에 유효 결과 있음
    reg signed [WORD_W-1:0] pending_data;       // Stage 1 ReLU 결과

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pending_enable <= 1'b0;
            pending_data   <= {WORD_W{1'b0}};
        end else begin
            pending_enable <= enable && valid_in;
            if(enable && valid_in) pending_data <= relu_data;
        end
    end

    // stage 2 : output (pending result first, then bypass)
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            valid_out <= 1'b0;
            data_out  <= {WORD_W{1'b0}};
        end else begin
            valid_out <= pending_enable;
            if(pending_enable) data_out <= pending_data;
            else if(!enable)   data_out <= data_in;        // bypass
        end
    end
endmodule
