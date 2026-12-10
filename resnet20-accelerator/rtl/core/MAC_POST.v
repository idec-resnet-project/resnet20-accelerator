
`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: post_mac
// Description:
//   MAC 누산 결과(넓은 비트폭, 소수부 2*Q_SCALE 비트)를 WORD_W 비트(소수부 Q_SCALE 비트)로
//   줄이는 후처리 모듈.  반올림(rounding) + 포화(saturation) 를 수행한다.
//
//   [비트 선택]  data_out = data_in[SIGN_POS : Q_SCALE]   (= 오른쪽으로 Q_SCALE 비트 시프트)
//
//   [반올림] guard / sticky 방식, "가장 가까운 값, 정확히 0.5 이면 0 에서 먼 쪽"
//     guard  = 잘려 나가는 비트 중 최상위 (0.5 자리)
//     sticky = 그 아래 비트들의 OR (0.5 보다 조금이라도 큰지)
//     양수 : guard = 1 이면 +1            (0.5 이상 올림)
//     음수 : guard = 1 && sticky = 1 이면 +1 (0.5 초과만 올림, 정확히 0.5 는 내림 = 0 에서 먼 쪽)
//
//   [포화] 결과가 WORD_W 범위를 넘으면 INT_MAX / INT_MIN 으로 고정
//     pos_overflow : 상위 비트가 넘쳤거나, 잘라낸 값이 이미 INT_MAX 이고 guard = 1 이라
//                    반올림 +1 하면 넘치는 경우까지 "미리" 검출
//     neg_overflow : 음수인데 상위 비트가 전부 1 이 아님 (INT_MIN 보다 작음)
//
//   [파이프라인] 2단
//     Stage 1 : 비트 선택 + 반올림/오버플로 판정 결과 저장
//     Stage 2 : 포화 또는 반올림 적용 -> data_out
//     => valid_in 후 2 clk 뒤에 valid_out
//////////////////////////////////////////////////////////////////////////////////

module post_mac #(
    parameter integer WORD_W = 16,              // 출력 비트폭
    parameter integer ACC_W  = WORD_W*2+1       // 입력 비트폭 기준 (실제 입력은 ACC_W+1 비트)
)(
    input  wire                     clk,
    input  wire                     rst_n,      // active-low, 비동기 리셋
    input  wire                     valid_in,   // mac_v3 의 valid_out
    input  wire signed [ACC_W:0]    data_in,    // mac_v3 의 누산 결과

    output reg                      valid_out,
    output reg signed [WORD_W-1:0]  data_out    // 반올림 + 포화된 결과
);

    localparam integer Q_SCALE = 10;                        // 잘라낼 소수 비트 수
    localparam integer SIGN_POS = WORD_W + Q_SCALE - 1;     // 출력의 부호 비트가 되는 입력 비트 위치

    localparam signed [WORD_W-1:0] INT_MAX =
        {1'b0, {(WORD_W-1){1'b1}}};

    localparam signed [WORD_W-1:0] INT_MIN =
        {1'b1, {(WORD_W-1){1'b0}}};

    // Stage 1 registers

    reg [WORD_W-1:0] data_slice;    // 잘라낸 결과 (반올림 전)
    reg round_reg;                  // 반올림 +1 여부
    reg pos_ovf_s1;                 // 양수 오버플로
    reg neg_ovf_s1;                 // 음수 오버플로

    reg proc;                       // Stage 1 에 유효 데이터 있음 (= Stage 2 의 valid)

    // Guard / Sticky rounding

    wire guard_bit;
    wire sticky_bit;
    wire round_up;

    assign guard_bit = data_in[Q_SCALE-1];

    assign sticky_bit = |data_in[Q_SCALE-2:0];

    // 양수 : guard 만 보면 됨 / 음수 : guard && sticky
    assign round_up = guard_bit &&
                      (!data_in[ACC_W] || sticky_bit);

    // Early saturation detection (V3.1)

    wire pos_overflow;
    wire neg_overflow;

    // 양수 : (부호 위치 이상에 1 이 있음) 또는 (잘라낸 값 = INT_MAX 이면서 guard = 1 -> 반올림하면 넘침)
    assign pos_overflow = !data_in[ACC_W] &&
        (
            (|data_in[ACC_W-1:SIGN_POS]) ||
            (&data_in[SIGN_POS-1:Q_SCALE-1])
        );

    // 음수 : 부호 위치 이상이 전부 1 이 아니면 INT_MIN 보다 작음
    assign neg_overflow = data_in[ACC_W] &&
                          !(&data_in[ACC_W-1:SIGN_POS]);


    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            data_slice <= 0;
            round_reg  <= 0;

            pos_ovf_s1 <= 0;
            neg_ovf_s1 <= 0;

            proc       <= 1'b0;
            data_out   <= 0;
            valid_out  <= 1'b0;
        end

        else
        begin

            // valid 2단 시프트 : valid_in -> proc -> valid_out
            proc      <= valid_in;
            valid_out <= proc;

            // Stage 1 : 비트 선택 + 판정 결과 저장
            if (valid_in)
            begin
                data_slice <= data_in[SIGN_POS:Q_SCALE];

                round_reg  <= round_up;
                pos_ovf_s1 <= pos_overflow;
                neg_ovf_s1 <= neg_overflow;
            end


            // STEP 5.1
            // Stage 2: Rounding + Saturation

            if (proc)
            begin
                if (pos_ovf_s1)
                    data_out <= INT_MAX;

                else if (neg_ovf_s1)
                    data_out <= INT_MIN;

                else
                    data_out <= data_slice + round_reg;
                end

        end
    end

endmodule
