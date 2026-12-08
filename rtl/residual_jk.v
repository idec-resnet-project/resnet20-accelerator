// Skip 덧셈 및 signed 포화 (2단)
`timescale 1ns / 1ps
// BITWIDTH >= 2
module residual_jk #(parameter integer BITWIDTH = 16)(
    input wire clk, rst_n, enable, valid_in,
    input wire signed [BITWIDTH-1:0] data_in, data_skip,
    output reg valid_out,
    output reg signed [BITWIDTH-1:0] data_out
);
    reg pending_valid;
    // 덧셈을 위해 1비트 부호 확장
    reg signed [BITWIDTH:0] pending_sum;
    // 상위 두 비트로 overflow 판단
    wire overflow = pending_sum[BITWIDTH] ^ pending_sum[BITWIDTH-1];
    // 부호에 따른 포화값 선택
    wire signed [BITWIDTH-1:0] limit_value =
        {pending_sum[BITWIDTH], {(BITWIDTH-1){~pending_sum[BITWIDTH]}}};
    wire signed [BITWIDTH-1:0] sat_value =
        overflow ? limit_value : pending_sum[BITWIDTH-1:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pending_valid <= 1'b0;
            pending_sum <= 0;
            valid_out <= 1'b0;
            data_out <= 0;
        end else begin

            // 1단: 합 등록 / 2단: 포화 출력
            pending_valid <= enable && valid_in;
            pending_sum <= $signed({data_in[BITWIDTH-1], data_in}) +
                           $signed({data_skip[BITWIDTH-1], data_skip});

            valid_out <= pending_valid;
            if (pending_valid)
                data_out <= sat_value;
            else if (!enable)
                data_out <= data_in;
        end
    end
endmodule
