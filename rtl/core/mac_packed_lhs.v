`timescale 1ns / 1ps
// 한 출력점의 마지막 누산값만 반올림·포화하고, 그 결과와 valid를 한 번 등록해 내보낸다.
module mac_packed #(
    parameter integer WORD_W   = 16,
    parameter integer ACC_W    = WORD_W*2+1,
    parameter integer ITER_CNT = 16,
    parameter integer Q_SCALE  = 10
)(
    input  wire                       clk,
    input  wire                       rst_n,
    input  wire                       enable,
    input  wire                       valid_in,
    input  wire        [ITER_CNT-1:0] iter, // 한 출력점에 더할 입력·가중치 쌍의 수
    input  wire signed [WORD_W-1:0]   fmap_in,
    input  wire signed [WORD_W-1:0]   weight_in,
    input  wire signed [WORD_W-1:0]   bias_in, // 첫 유효 탭에서만 쓰는 Q5.10 편향

    output reg                        valid_out,
    output reg  signed [WORD_W-1:0]   data_out
);

    // ACC_W는 최상위 비트 번호이므로 R7에서 proc_data는 [47:0]이다. 비트열을 post_mac의 signed 입력으로 넘긴다.
    wire        [ACC_W:0]    proc_data;
    wire        [WORD_W-1:0] rounded_data;
    wire                     mac_proc;
    wire                     valid_out_mac;
    wire                     valid_out_post_mac;
    wire                     valid_mux;
    wire signed [WORD_W-1:0] data_out_wire;

    // 명령이 켜져 있거나 누산 진행·완료·후처리 완료 중이면 반올림 경로를 고른다. 이 선택선 자체는 출력 valid가 아니다.
    assign valid_mux = valid_out_post_mac || mac_proc || enable || valid_out_mac;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_out <= 0;
            data_out  <= 0;
        end else begin
            // 직전 에지의 후처리 결과와 valid를 한 쌍으로 등록한다. 우회한 입력의 valid는 상위 mac_accumulate가 따로 만든다.
            valid_out <= valid_out_post_mac;
            data_out  <= data_out_wire;
        end
    end

    mux #(
        .WORD_W (WORD_W)
    ) uut_mux (
        // x는 원래 입력, y는 반올림·포화가 끝난 값이다.
        .data_x   (fmap_in),
        .data_y   (rounded_data),
        .enable   (valid_mux),
        .data_out (data_out_wire)
    );

    mac_v3 #(
        .WORD_W   (WORD_W),
        .ACC_W    (ACC_W),
        .ITER_CNT (ITER_CNT),
        .Q_SCALE  (Q_SCALE)
    ) uut_mac (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (enable),
        .valid_in  (valid_in),
        .iter      (iter),
        .fmap_in   (fmap_in),
        .weight_in (weight_in),
        .bias_in   (bias_in),
        // proc는 아직 처리 중이라는 뜻이고 valid_out_mac은 마지막 탭까지 누산한 결과가 나왔다는 뜻이다.
        .proc      (mac_proc),
        .valid_out (valid_out_mac),
        .data_out  (proc_data)
    );

    post_mac #(
        .WORD_W  (WORD_W),
        .ACC_W   (ACC_W),
        .Q_SCALE (Q_SCALE)
    ) uut_post_mac (
        .clk       (clk),
        .rst_n     (rst_n),
        // 완성된 출력점만 받으므로 탭마다 반올림해서 오차를 누적하지 않는다.
        .valid_in  (valid_out_mac),
        .valid_out (valid_out_post_mac),
        .data_in   (proc_data),
        .data_out  (rounded_data)
    );
endmodule
