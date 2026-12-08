//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 14:07:48
// Design Name:
// Module Name: mac_packed
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   MAC 블록 래퍼 : mac_v3 (곱셈-누산) + post_mac (반올림/포화) + bypass mux + 출력 레지스터
//
//     fmap_in ─┬───────────────────────────────┐
//              │                               ▼ data_x
//              └─> mac_v3 ──> post_mac ──> [mux] ──> (출력 레지스터) ──> data_out
//                  (3단)       (2단)          ▲ data_y
//
//   * enable = 1 (또는 MAC 이 아직 처리 중) : MAC 결과(rounded_data) 출력
//   * enable = 0 이고 MAC 이 완전히 비어 있음 : fmap_in 을 1 clk 늦춰 그대로 통과 (bypass)
//   * 지연 : 윈도우 마지막 입력 -> data_out / valid_out 까지 레지스터 6단 (mac_v3 3 + post_mac 2 + 출력 1)
//   * valid_out 은 MAC 결과에 대해서만 나옴. bypass 일 때의 valid 는 conv_valid_dcd 가 만들어 줌
//
// Dependencies: mac_v3, post_mac, mux
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////
`include "./core_rtl/MAC.v"
`include "./core_rtl/MAC_POST.v"
`include "./core_rtl/MUX.v"

`timescale 1ns / 1ps
module mac_packed#(
    parameter integer WORD_W   = 16, //input data size = 16
    parameter integer ACC_W    = WORD_W*2+1, // 누산기 비트폭 기준 (mac_v3 / post_mac 에 전달)
    parameter integer ITER_CNT = 16          // iter 포트 비트폭
)(
    input   wire                            clk,
    input   wire                            rst_n,   // active-low 리셋
    input   wire                            enable, //en = 0 -> data bypass, en = 1 -> using mac
    input   wire                            valid_in, //valid_in = 1 -> data is valid, valid_in = 0 -> data is invalid
    input   wire           [ITER_CNT-1:0]   iter, //if iteration = 3 -> Y = X0W0 + X1W1 + X2W2 + bias (iter = 0 -> Y = bias)
    input   wire    signed [WORD_W-1:0]     fmap_in,     //feature value
    input   wire    signed [WORD_W-1:0]     weight_in, //weight value
    input   wire    signed [WORD_W-1:0]     bias_in, //bias value (윈도우 첫 입력 클럭에 캡처)

    output  reg                             valid_out, //valid_out = 1 -> data is valid, valid_out = 0 -> data is invalid
    output  reg     signed [WORD_W-1:0]     data_out //mac --out_data--> other
    );


    wire          [ACC_W:0]     proc_data;          // mac_v3 누산 결과 (반올림 전)
    wire          [WORD_W-1:0]  rounded_data;       // post_mac 결과 (반올림 + 포화)
    wire                        mac_proc;           // mac_v3 처리 중 (입력 대기 / 파이프라인)
    wire                        valid_out_mac;      // mac_v3 결과 valid
    wire                        valid_out_post_mac; // post_mac 결과 valid
    wire                        valid_mux;          // 1 : MAC 결과 선택, 0 : bypass(fmap_in) 선택
    wire   signed [WORD_W-1:0]  data_out_wire;      // mux 출력 (출력 레지스터 입력)

    // MAC 이 켜져 있거나, 꺼졌더라도 파이프라인 어딘가에 데이터가 남아 있으면 MAC 결과 경로 유지
    assign  valid_mux = valid_out_post_mac||mac_proc||enable||valid_out_mac;

    // 출력 레지스터 (1단)
    always @ (posedge clk or negedge rst_n)
    begin
    if(!rst_n)
    begin
        valid_out <= 0;
        data_out  <= 0;
    end

    else
    begin
        valid_out <= valid_out_post_mac;
        data_out  <= data_out_wire;
    end

   end

    // bypass 선택 : data_x = 입력 그대로, data_y = MAC 결과
    mux#(
    .WORD_W(WORD_W)
    ) uut_mux
    (
    .data_x(fmap_in),
    .data_y(rounded_data),
    .enable(valid_mux),
    .data_out(data_out_wire)
    );

    // 곱셈-누산 (bias + Σ fmap*weight)
    mac_v3
    #(
    .WORD_W(WORD_W),
    .ACC_W(ACC_W),
    .ITER_CNT(ITER_CNT)
    )
    uut_mac
    (
    .clk(clk),
    .rst_n(rst_n),
    .enable(enable), //en = 0 -> 새 윈도우 시작 안 함
    .valid_in(valid_in), //valid_in = 1 -> data is valid, valid_in = 0 -> data is invalid
    .iter(iter),
    .fmap_in(fmap_in),
    .weight_in(weight_in),
    .bias_in(bias_in),
    .proc(mac_proc),
    .valid_out(valid_out_mac),
    .data_out(proc_data) //mac_v3 -> post_mac (반올림 전 넓은 비트폭)
    );


    // 반올림 + 포화 -> WORD_W 비트
    post_mac
    #(
    .WORD_W(WORD_W),
    .ACC_W(ACC_W)
    )
    uut_post_mac
    (
    .clk(clk),
    .rst_n(rst_n),
    .valid_in(valid_out_mac),
    .valid_out(valid_out_post_mac),
    .data_in(proc_data),
    .data_out(rounded_data)
    );

endmodule
