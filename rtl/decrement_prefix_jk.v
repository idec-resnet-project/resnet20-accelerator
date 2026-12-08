// Prefix 방식의 unsigned 감산기
`timescale 1ns / 1ps

module decrement_prefix_jk #(parameter integer W=16)(
    input wire [W-1:0] value,
    output wire [W-1:0] result
);
    // 최하위 비트 반전
    assign result[0] = ~value[0];
    genvar b;
    generate for (b=1; b<W; b=b+1) begin : g_bit
        // 하위 비트가 모두 0이면 borrow 전달
        assign result[b] = value[b] ^ (~|value[b-1:0]);
    end endgenerate
endmodule
