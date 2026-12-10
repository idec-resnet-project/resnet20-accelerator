
`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: mac_v3
// Description:
//   MAC (Multiply-Accumulate) 연산 코어 : 한 윈도우에 대해
//       data_out = bias + Σ (fmap_in[k] * weight_in[k])   (k = 0 .. iter-1)
//   를 계산한다. 반올림/포화 전의 "넓은 비트폭" 누산 결과를 그대로 내보내고,
//   16bit 로 줄이는 작업은 뒤의 post_mac 이 담당한다.
//
//   [고정소수점 형식]
//     Q_SCALE = 10 -> 입력(fmap / weight / bias)은 소수부 10비트 (16bit 기준 Q5.10)
//     곱셈 결과는 소수부 20비트 -> bias 도 Q_SCALE 만큼 왼쪽으로 밀어서(bias_ext) 소수점을 맞춤
//     data_out 은 ACC_W+1 비트, 소수부 20비트
//
//   [윈도우 / iter 규칙]
//     * 윈도우 첫 입력 클럭에 iter 값을 보고 남은 입력 수를 iter_cnt(다운카운터)에 저장
//     * iter = N (N >= 1) : 입력 N 개를 받은 뒤 결과 1개 출력
//     * iter = 0          : 입력 1개를 받되 fmap 을 0 으로 강제 -> 결과 = bias (bias-only)
//     * 윈도우가 시작되면 enable 이 내려가도 그 윈도우는 끝까지 받음 (accept 조건 참고)
//     * 입력 사이에 valid_in 이 끊겨도 카운터는 유지됨 (받은 개수만 셈)
//
//   [파이프라인] 3단
//     Stage 1 : 입력 캡처 (fmap, weight, bias, first/last 플래그)
//     Stage 2 : 곱셈 (fmap * weight)
//     Stage 3 : 누산 (첫 데이터면 bias 부터 시작) -> 마지막 데이터면 data_out / valid_out
//     => 윈도우 마지막 입력 후 3 clk 뒤에 valid_out = 1 (1 clk 펄스)
//
//   [proc] 윈도우 입력 중이거나 파이프라인에 데이터가 남아 있으면 1 (mac_packed 의 출력 선택에 사용)
//
//   * 이 모듈의 reset 은 동기식 (always @(posedge clk) 안에서 rst_n 검사)
//////////////////////////////////////////////////////////////////////////////////

module mac_v3
#(
    parameter integer WORD_W   = 16,            // 입력 데이터 비트폭
    parameter integer ACC_W    = WORD_W*2+1,    // 누산기 비트폭 기준 (실제 레지스터는 ACC_W+1 비트)
    parameter integer ITER_CNT = 5              // iter 포트 비트폭
)
(
    input  wire                     clk,
    input  wire                     rst_n,      // active-low, 동기 리셋
    input  wire                     enable,     // 1 이면 새 윈도우 시작 가능
    input  wire                     valid_in,   // 입력 데이터 유효
    input  wire [ITER_CNT-1:0]      iter,       // 윈도우당 곱셈 개수 (첫 입력 클럭에만 사용)

    input  wire signed [WORD_W-1:0] fmap_in,    // feature map 값
    input  wire signed [WORD_W-1:0] weight_in,  // weight 값
    input  wire signed [WORD_W-1:0] bias_in,    // bias 값 (윈도우 첫 입력 클럭에만 캡처)

    output wire                     proc,       // MAC 동작 중 (입력 대기 / 파이프라인 진행)
    output reg                      valid_out,  // 결과 유효 (1 clk 펄스)
    output reg signed [ACC_W:0]     data_out    // 누산 결과 (반올림 전, 소수부 2*Q_SCALE 비트)
);

    localparam integer Q_SCALE = 10;            // 소수부 비트 수


    //========================================
    // Input Control
    //   iter_cnt : 현재 윈도우에서 "앞으로 더 받을" 입력 수 (0 이면 다음 입력이 새 윈도우의 첫 입력)
    //========================================

    reg [ITER_CNT-1:0] iter_cnt;

    wire count_zero;    // iter_cnt == 0
    wire input_busy;    // 윈도우 입력 진행 중

    wire accept;        // 이번 클럭 입력을 받음
    wire first_in;      // 이번 입력이 윈도우 첫 입력
    wire last_in;       // 이번 입력이 윈도우 마지막 입력
    wire zero_iter;     // iter = 0 (bias-only) 윈도우

    assign count_zero = !(|iter_cnt);

    assign input_busy = !count_zero;

    // 새 윈도우는 enable 일 때만 시작, 진행 중인 윈도우는 enable 과 무관하게 계속 받음
    assign accept =
        valid_in && (enable || input_busy);

    assign first_in = count_zero;

    // 첫 입력이면 iter <= 1 일 때 바로 마지막, 진행 중이면 남은 수가 1 일 때 마지막
    assign last_in =
        count_zero ? (iter <= 1)
                   : (iter_cnt == 1);

    assign zero_iter =
        count_zero && (iter == 0);


    //========================================
    // Stage 1 Registers (입력 캡처)
    //========================================

    reg signed [WORD_W-1:0] fmap;
    reg signed [WORD_W-1:0] weight;
    reg signed [WORD_W-1:0] bias_s1;

    reg valid_s1;
    reg first_s1;
    reg last_s1;


    //========================================
    // Stage 2 Registers (곱셈 결과)
    //========================================

    reg signed [WORD_W*2-1:0] multi;    // fmap * weight (소수부 2*Q_SCALE 비트)
    reg signed [WORD_W-1:0]   bias_s2;

    reg valid_s2;
    reg first_s2;
    reg last_s2;


    //========================================
    // MAC Processing Status
    //   입력 대기 중이거나 Stage 1/2 에 데이터가 있으면 1
    //========================================

    assign proc =
        input_busy || valid_s1 || valid_s2;


    //========================================
    // Stage 3 Accumulator
    //   bias_ext : bias 를 부호 확장 + Q_SCALE 만큼 왼쪽 시프트 -> 곱셈 결과와 소수점 위치 맞춤
    //   acc_base : 윈도우 첫 데이터면 bias 에서, 아니면 이전 누산값에서 시작
    //========================================

    reg signed [ACC_W:0] acc;

    wire signed [ACC_W:0] bias_ext;
    wire signed [ACC_W:0] acc_base;
    wire signed [ACC_W:0] acc_next;

    assign bias_ext = {
        {(ACC_W+1-WORD_W-Q_SCALE)
        {bias_s2[WORD_W-1]}},       // 부호 확장
        bias_s2,
        {Q_SCALE{1'b0}}             // << Q_SCALE
    };

    assign acc_base =
        first_s2 ? bias_ext : acc;

    assign acc_next =
        acc_base + multi;


    //========================================
    // Input Down Counter
    //   첫 입력 : iter > 1 이면 iter-1 저장 (남은 입력 수), 아니면 0 (윈도우 1개짜리)
    //   이후    : 입력 받을 때마다 1 감소
    //========================================

    always @(posedge clk)
    begin
        if (!rst_n)
        begin
            iter_cnt <= 0;
        end
        else
        begin
            if (accept)
            begin
                if (count_zero)
                begin
                    if (iter > 1)
                        iter_cnt <= iter - 1'b1;
                    else
                        iter_cnt <= 0;
                end
                else
                begin
                    iter_cnt <= iter_cnt - 1'b1;
                end
            end
        end
    end


    //========================================
    // Stage 1: Input Capture
    //========================================

    always @(posedge clk)
    begin
        if (!rst_n)
        begin
            fmap     <= 0;
            weight   <= 0;
            bias_s1  <= 0;

            valid_s1 <= 0;
            first_s1 <= 0;
            last_s1  <= 0;
        end
        else
        begin

            valid_s1 <= accept;

            if (accept)
            begin

                // Bias-only operation (iter = 0 : 곱셈 항을 0 으로 만들어 결과 = bias)
                if (zero_iter)
                    fmap <= 0;
                else
                    fmap <= fmap_in;

                weight <= weight_in;

                first_s1 <= first_in;
                last_s1  <= last_in;

                // Capture bias once per window
                if (first_in)
                    bias_s1 <= bias_in;

            end
        end
    end


    //========================================
    // Stage 2: Multiplication
    //========================================

    always @(posedge clk)
    begin
        if (!rst_n)
        begin
            multi    <= 0;
            bias_s2  <= 0;

            valid_s2 <= 0;
            first_s2 <= 0;
            last_s2  <= 0;
        end
        else
        begin

            valid_s2 <= valid_s1;

            if (valid_s1)
            begin

                multi <= $signed(fmap)
                       * $signed(weight);

                first_s2 <= first_s1;
                last_s2  <= last_s1;

                // Transfer bias with first data
                if (first_s1)
                    bias_s2 <= bias_s1;

            end
        end
    end


    //========================================
    // Stage 3: Accumulation and Output
    //   마지막 데이터 : 누산 결과를 data_out 으로 내보내고 valid_out 1 clk 펄스
    //                   (acc 는 갱신하지 않음 -> 다음 윈도우는 first 로 bias 부터 다시 시작)
    //   그 외         : acc 에 누산
    //========================================

    always @(posedge clk)
    begin
        if (!rst_n)
        begin
            acc       <= 0;
            data_out  <= 0;
            valid_out <= 0;
        end
        else
        begin

            valid_out <= 1'b0;

            if (valid_s2)
            begin

                if (last_s2)
                begin
                    data_out  <= acc_next;
                    valid_out <= 1'b1;
                end
                else
                begin
                    acc <= acc_next;
                end

            end
        end
    end

endmodule
