// 고정소수점 반올림 및 signed 포화 (절반은 0에서 멀어지는 방향)
`timescale 1ns / 1ps

module quantizer_jk #(
    parameter integer IN_W = 34,
    parameter integer FRAC_W = 10,
    parameter integer OUT_W = 16
)(
    input wire signed [IN_W-1:0] data_in,
    output wire signed [OUT_W-1:0] data_out
);

    // 반올림 전 범위 초과 여부 확인
    // 좁은 비트 폭의 반올림 경로
    generate if (FRAC_W > 0 && IN_W-FRAC_W >= OUT_W) begin : g_narrow
        localparam integer UPPER_W = IN_W-FRAC_W;
        wire signed [UPPER_W-1:0] upper = data_in[IN_W-1:FRAC_W];
        wire [FRAC_W-1:0] low_bits = data_in[FRAC_W-1:0];
        localparam [FRAC_W-1:0] HALF = {1'b1, {(FRAC_W-1){1'b0}}};
        localparam [OUT_W-1:0] MAX_VALUE = {1'b0, {(OUT_W-1){1'b1}}};
        localparam [OUT_W-1:0] MIN_VALUE = {1'b1, {(OUT_W-1){1'b0}}};
        // 산술 시프트의 floor 특성을 반영한 반올림
        wire increment = data_in[IN_W-1] ? (low_bits > HALF) : (low_bits >= HALF);
        wire [UPPER_W-OUT_W:0] top_bits = upper[UPPER_W-1:OUT_W-1];
        // 상위 비트의 부호 확장 여부 확인
        wire in_range = (~|top_bits) | (&top_bits);
        wire [OUT_W-1:0] lower = upper[OUT_W-1:0];
        // 출력 폭만큼만 덧셈
        wire [OUT_W-1:0] rounded_small = lower + increment;
        // 범위 초과 및 반올림 overflow 포화
        assign data_out = !in_range ? (upper[UPPER_W-1] ? MIN_VALUE : MAX_VALUE) :
                          (lower == MAX_VALUE ? MAX_VALUE : rounded_small);
    // 기타 파라미터용 계산 경로
    end else begin : g_original
    localparam integer ROUND_W = IN_W - FRAC_W + 1;
    wire signed [ROUND_W-1:0] rounded;
    if (FRAC_W == 0) begin : g_integer
        assign rounded = data_in;
    end else begin : g_round
        // 절반은 0에서 멀어지는 방향으로 반올림
        localparam [FRAC_W-1:0] HALF = {1'b1, {(FRAC_W-1){1'b0}}};
        wire [FRAC_W-1:0] low_bits = data_in[FRAC_W-1:0];
        wire increment = data_in[IN_W-1] ? (low_bits > HALF) : (low_bits >= HALF);
        wire signed [ROUND_W-1:0] upper = data_in >>> FRAC_W;
        assign rounded = upper + $signed({{(ROUND_W-1){1'b0}}, increment});
    end

    saturate #(
        .IN_W   (ROUND_W),
        .OUT_W  (OUT_W)
    ) u_saturate(
        .data_in(rounded),
        .data_out(data_out)
    );
    end endgenerate
endmodule
