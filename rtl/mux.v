// 기존 yjw RTL 재사용 (연산 로직 유지).
// 2:1 MUX (enable: 0=x, 1=y)
`timescale 1ns / 1ps

module mux

#(
parameter integer WORD_W = 16
)
(

    input  wire [WORD_W-1:0] data_x,
    input  wire [WORD_W-1:0] data_y,
    input  wire              enable,
    output wire [WORD_W-1:0] data_out
    );

    // 조합논리 경로
    assign data_out = (enable) ? data_y : data_x;

endmodule