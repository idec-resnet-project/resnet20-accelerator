`timescale 1ns / 1ps
// MAC 출력 레지스터 앞의 조합 선택기다. 여기서는 데이터를 고를 뿐 valid나 지연을 만들지 않는다.
module mux #(
    parameter integer WORD_W = 16
)(
    input  wire [WORD_W-1:0] data_x,
    input  wire [WORD_W-1:0] data_y,
    input  wire              enable,
    output wire [WORD_W-1:0] data_out
);

    // 상위의 valid_mux가 1이면 후처리한 data_y, 0이면 가공하지 않은 fmap 입력 data_x를 고른다.
    assign data_out = enable ? data_y : data_x;
endmodule
