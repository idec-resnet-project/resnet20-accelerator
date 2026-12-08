`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 12:16:12
// Design Name:
// Module Name: residual_packed
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   Residual 블록 래퍼 : residual_unit (skip 덧셈 + 포화) + bypass mux + 출력 레지스터
//
//     data_in ─┬──────────────────────────┐
//              │                          ▼ data_x
//              └─> residual_unit ──> [mux] ──> (출력 레지스터) ──> data_out
//     data_skip ──────┘  (3단)           ▲ data_y
//
//   * residual_unit 파이프라인에 데이터가 있는 동안(proc / done / valid) : 덧셈 결과 출력
//   * 그 외 (enable = 0 포함)                                              : data_in 을 1 clk 늦춰 통과 (bypass)
//   * 지연 : valid_in -> valid_out 레지스터 4단 (residual_unit 3 + 출력 1)
//   * bypass 일 때의 valid 는 conv_valid_dcd 가 만들어 줌
//
// Dependencies: residual_unit, mux
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////
`include "./core_rtl/RESIDUAL.v"
`include "./core_rtl/MUX.v"

module residual_packed

#(
parameter integer WORD_W = 16                     // 데이터 비트폭
)
    (
      input  wire                     clk,
      input  wire                     rst_n,      // active-low 리셋
      input  wire                     enable,     // 1 : residual 덧셈 사용, 0 : bypass
      input  wire                     valid_in,   // 입력 유효 (conv_valid_dcd 에서)
      input  wire signed [WORD_W-1:0] data_in,    // 메인 경로 (MAC 결과)
      input  wire signed [WORD_W-1:0] data_skip,  // skip 경로 (MAC 결과와 정렬된 residual)

      output reg                                valid_out,
      output reg  signed [WORD_W-1:0]           data_out

    );

    wire    [WORD_W-1:0]    resi_data;          // residual_unit 덧셈 결과
    wire                    valid_mux;          // 1 : 덧셈 결과 선택, 0 : bypass
    wire                    proc_resi;          // residual_unit Stage 1 유효
    wire                    valid_resi;         // residual_unit 결과 유효
    wire                    done_resi;          // residual_unit Stage 2 유효
    wire    signed [WORD_W-1:0] data_out_wire;  // mux 출력 (출력 레지스터 입력)
    // 파이프라인 어느 단에든 데이터가 있으면 덧셈 결과 경로 선택
    assign                  valid_mux = valid_resi || proc_resi || done_resi;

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
            valid_out   <= valid_resi;
            data_out    <= data_out_wire;
        end
    end
    //assign                  valid_out = valid_resi;

    // skip 덧셈 + 포화
    residual_unit
    #(
    .WORD_W(WORD_W)
    )uut_residual
    (
        .clk        (clk),
        .rst_n      (rst_n),
        .enable     (enable),
        .valid_in   (valid_in),
        .data_in    (data_in),
        .data_skip  (data_skip),
        .done       (done_resi),
        .proc       (proc_resi),
        .valid_out  (valid_resi),
        .data_out   (resi_data)
    );

    // bypass 선택 : data_x = 입력 그대로, data_y = 덧셈 결과
    mux
    #(
    .WORD_W(WORD_W)
    )
    uut_mux
    (
        .data_x     (data_in),
        .data_y     (resi_data),
        .enable     (valid_mux),
        .data_out   (data_out_wire)
    );
endmodule
