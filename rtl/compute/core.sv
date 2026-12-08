`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 12:16:12
// Design Name:
// Module Name: conv_top   (실제 module 이름은 core)
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   CNN(ResNet) conv 연산 코어 최상위 모듈
//   한 픽셀(윈도우)에 대해 아래 순서로 처리한다. 각 블록은 config enable 로 켜고 끌 수 있다.
//
//     in_data / kernel_data / bias_data
//        │
//        ▼
//     [MAC] ──> [Residual(+skip)] ──> [ReLU] ──> [Pooling(Max / GAP)] ──> out_data
//                    ▲                                (lane 0 만)
//     residual_data ─┴─ residual_data_capture (FIFO 로 MAC 결과와 타이밍 정렬)
//
//   * 블록이 꺼져 있으면 (enable = 0) 데이터는 그 블록 출력 레지스터 1단만 지나 그대로 통과 (bypass)
//   * valid 는 conv_valid_dcd 가 켜진/꺼진 블록에 맞춰 이어 줌
//   * PARALLEL_PC 개의 lane 이 MAC -> Residual -> ReLU 를 병렬로 수행
//     (Pooling 과 최종 out_data 는 lane 0 결과만 사용, valid 도 lane 0 기준)
//   * 고정소수점 : 소수부 10비트 (mac_v3 / post_mac 의 Q_SCALE = 10)
//   * config enable 들은 내부에서 1단 레지스터한 값(*_enable_reg)을 사용
//   * out_data / out_enable 은 Pooling 출력을 한 번 더 레지스터한 값
//
// Dependencies:
//   conv_valid_dcd, residual_data_capture, mac_packed(mac_v3, post_mac),
//   residual_packed(residual_unit), ReLU_packed(ReLU),
//   pooling_packed(pooling_unit, maxpool, avgpool), mux
//
// Revision:
// Revision 0.02 - residual_data 를 MAC 결과와 정렬 (residual_data_capture FIFO)
//                 이전에는 residual_data 포트가 data_skip 에 직결되어 MAC 결과가 나오는
//                 시점(마지막 입력 + 7 clk)의 포트 값(= 다음 윈도우 값 / idle 0)을 더했음
// Revision 0.01 - File Created
// Additional Comments:
//   residual_data : MAC 윈도우마다 1개. 윈도우 마지막 입력 클럭에 유효하면 됨
//                   (윈도우 입력 동안 유지해도 동일). 내부 FIFO 가 MAC 결과와 맞춰서 더함
//////////////////////////////////////////////////////////////////////////////////

`include "./core_rtl/CORE_DCD.v"
`include "./core_rtl/RESIDAUL_FIFO.v"

`include "MAC_TOP.V"
`include "POOL_TOP.V"
`include "ReLU_TOP.v"
`include "RESIDUAL_TOP.v"

module core
#(
    parameter integer BITWIDTH = 16,                    // 데이터 비트폭 (1 lane)
    parameter integer BITWIDTH_MAC_ITERATION     = 16,  // mac_iteration 포트 비트폭
    parameter integer BITWIDTH_POOLING_ITERATION = 16,  // pooling_iteration 포트 비트폭
    parameter integer BITWIDTH_GAP_ITERATION     = 16,  // gap_iteration 포트 비트폭
    // parallelism
    parameter integer PARALLEL_PC                = 1,   // 병렬 lane 수 (입력 채널 방향)
    parameter integer PARALLEL_PF                = 1    // (현재 미사용, residual_data_capture 로 전달만 함)
)
(
    input  wire                                  clk,
    input  wire                                  nrst,              // active-low, 비동기 리셋

    // config
    input  wire                                  mac_enable,        // 1 : MAC 사용, 0 : bypass
    input  wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,     // MAC 윈도우당 곱셈 개수 (0 이면 bias 만)
    input  wire                                  residual_enable,   // 1 : skip 덧셈 사용
    input  wire                                  relu_enable,       // 1 : ReLU 사용
    input  wire                                  pooling_enable,    // 1 : Max pooling 사용
    input  wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration, // Max pooling 윈도우 크기
    input  wire                                  gap_enable,        // 1 : Global Average Pooling 사용
    input  wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,     // GAP 윈도우 크기 (2 의 거듭제곱)

    // input
    input  wire                                  in_enable,         // 입력 데이터 유효 (= 체인 입력 valid)
    input  wire [PARALLEL_PC*BITWIDTH-1:0]         in_data,         // feature map (lane 별 packed)
    input  wire [PARALLEL_PC*BITWIDTH-1:0]         kernel_data,     // weight      (lane 별 packed)
    input  wire [PARALLEL_PC*BITWIDTH-1:0]         bias_data,       // bias        (lane 별 packed)
    input  wire [PARALLEL_PC*BITWIDTH-1:0]         residual_data,   // skip 데이터 (lane 별 packed)
    // resi data 는 외부(컨트롤러)에서 받음 : MAC 윈도우 마지막 입력 클럭에 유효
    // MAC 결과와의 정렬은 내부 residual_data_capture FIFO 가 담당

    // output
    output reg                                   out_enable,        // 출력 데이터 유효
    output reg  [BITWIDTH-1:0]                     out_data         // 최종 결과 (lane 0)
);

    //=======================================================================
    // data
    //=======================================================================
    wire [PARALLEL_PC*BITWIDTH-1:0] mac_out;            // MAC 블록 출력
    wire [PARALLEL_PC*BITWIDTH-1:0] ReLU_out;           // ReLU 블록 출력
    wire [PARALLEL_PC*BITWIDTH-1:0] residual_out;       // Residual 블록 출력
    wire [BITWIDTH-1:0]             pooling_out;        // Pooling 블록 출력 (lane 0)
    wire [PARALLEL_PC*BITWIDTH-1:0] residual_skip;      // MAC 결과와 정렬된 residual (packed)
    wire                          residual_overflow;  // 디버그용 (FIFO 넘침, sticky)


    //=======================================================================
    // valid
    //=======================================================================
    // 모듈 -> 디코더 (lane 별)
    wire [PARALLEL_PC-1:0] valid_out_mac;
    wire [PARALLEL_PC-1:0] valid_out_relu;
    wire [PARALLEL_PC-1:0] valid_out_residual;
    wire                   valid_out_pooling;

    // 디코더 -> 모듈
    wire mac_valid_in;
    wire relu_valid_in;
    wire residual_valid_in;
    wire pooling_valid_in;
    wire chain_valid_out;       // 체인 최종 valid (-> out_enable)

    //=======================================================================
    // config 레지스터
    //   config enable 들을 1단 레지스터해서 내부 블록에 사용
    //   + 최종 출력 레지스터 (out_data / out_enable)
    //=======================================================================
    reg mac_enable_reg;
    reg relu_enable_reg;
    reg residual_enable_reg;
    reg pooling_enable_reg;
    reg gap_enable_reg;

    always @(posedge clk or negedge nrst)
    begin
        if (!nrst)
        begin
            mac_enable_reg          <= 1'b0;
            relu_enable_reg         <= 1'b0;
            residual_enable_reg     <= 1'b0;
            pooling_enable_reg      <= 1'b0;
            gap_enable_reg          <= 1'b0;
            out_data                <= {BITWIDTH{1'b0}};
            out_enable              <= 1'b0;
        end
        else
        begin
            mac_enable_reg      <= mac_enable;
            relu_enable_reg     <= relu_enable;
            residual_enable_reg <= residual_enable;
            pooling_enable_reg  <= pooling_enable;
            gap_enable_reg      <= gap_enable;
            out_data            <= pooling_out;
            out_enable          <= chain_valid_out;
        end
    end

    //=======================================================================
    // valid 체인 디코더
    //   켜진 블록은 블록의 valid_out 을, 꺼진 블록은 1 clk 지연한 앞 단 valid 를
    //   다음 블록의 valid_in 으로 연결 (MAC -> RES -> ReLU -> POOL)
    //=======================================================================
    // 꺼진 블록의 valid 를 1클럭 지연하는 레지스터가 dcd 안에 있어 clk / reset 연결
    conv_valid_dcd uut_valid_dcd
    (
        .clk                (clk),
        .nrst               (nrst),

        .mac_enable         (mac_enable_reg),
        .relu_enable        (relu_enable_reg),
        .residual_enable    (residual_enable_reg),
        .pooling_enable     (pooling_enable_reg),
        .gap_enable         (gap_enable_reg),

        .in_valid           (in_enable),

        .mac_valid_out      (valid_out_mac[0]),
        .relu_valid_out     (valid_out_relu[0]),
        .residual_valid_out (valid_out_residual[0]),
        .pooling_valid_out  (valid_out_pooling),

        .mac_valid_in       (mac_valid_in),
        .relu_valid_in      (relu_valid_in),
        .residual_valid_in  (residual_valid_in),
        .pooling_valid_in   (pooling_valid_in),

        .valid_out          (chain_valid_out)
    );

    //=======================================================================
    // residual 정렬 FIFO
    //   push : MAC 윈도우 마지막 입력 클럭의 residual_data
    //   pop  : MAC valid_out 클럭 -> 같은 클럭에 residual 의 data_skip 으로 사용
    //   reset 은 MAC 과 같은 타이밍 (rst_reg_all 에서 1단) 이라 윈도우 카운터가 MAC 과 같이 시작
    //=======================================================================
    residual_data_capture
    #(
        .WORD_W(BITWIDTH),
        .BITWIDTH_MAC_ITERATION(BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION(BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION(BITWIDTH_GAP_ITERATION),
        .PARALLEL_PC(PARALLEL_PC),
        .PARALLEL_PF(PARALLEL_PF)
    )
    uut_residual_data_capture
    (
        .clk                (clk),
        .nrst               (nrst),
        .mac_enable         (mac_enable_reg),
        .residual_enable    (residual_enable_reg),
        .mac_valid_in       (mac_valid_in),
        .mac_iteration      (mac_iteration),
        .mac_valid_out      (valid_out_mac[0]),
        .residual_data      (residual_data),
        .residual_data_out  (residual_skip),
        .overflow           (residual_overflow)
    );

    //=======================================================================
    // lane: MAC -> residual -> ReLU
    //   lane i 는 각 packed 버스의 [i*BITWIDTH +: BITWIDTH] 구간을 처리
    //=======================================================================
    genvar i;
    generate
    for (i = 0; i < PARALLEL_PC; i = i + 1)
    begin : g_lane

        // MAC : bias + Σ (in_data * kernel_data) -> 반올림 / 포화 -> BITWIDTH
        mac_packed
        #(
            .WORD_W   (BITWIDTH),
            .ACC_W    (BITWIDTH*2+1),
            .ITER_CNT (BITWIDTH_MAC_ITERATION)
        )
        uut_mac
        (
            .clk       (clk),
            .rst_n     (nrst),
            .enable    (mac_enable_reg),
            .valid_in  (mac_valid_in),
            .iter      (mac_iteration),
            .fmap_in   (in_data[i*BITWIDTH +: BITWIDTH]),
            .weight_in (kernel_data[i*BITWIDTH +: BITWIDTH]),
            .bias_in   (bias_data[i*BITWIDTH +: BITWIDTH]),
            .valid_out (valid_out_mac[i]),
            .data_out  (mac_out[i*BITWIDTH +: BITWIDTH])
        );



        // Residual : MAC 결과 + skip (포화)
        residual_packed
        #(
            .WORD_W (BITWIDTH)
        )
        uut_residual
        (
            .clk       (clk),
            .rst_n     (nrst),
            .enable    (residual_enable_reg),
            .valid_in  (residual_valid_in),
            .data_in   (mac_out[i*BITWIDTH +: BITWIDTH]),
            .data_skip (residual_skip[i*BITWIDTH +: BITWIDTH]),
            .valid_out (valid_out_residual[i]),
            .data_out  (residual_out[i*BITWIDTH +: BITWIDTH])
        );

        // ReLU : 음수 -> 0
        ReLU_packed
        #(
            .WORD_W (BITWIDTH)
        )
        uut_ReLU
        (
            .clk       (clk),
            .rst_n     (nrst),
            .enable    (relu_enable_reg),
            .valid_in  (relu_valid_in),
            .data_in   (residual_out[i*BITWIDTH +: BITWIDTH]),
            .valid_out (valid_out_relu[i]),
            .data_out  (ReLU_out[i*BITWIDTH +: BITWIDTH])
        );
    end
    endgenerate

    //=======================================================================
    // pooling (lane 0)
    //   pooling_enable -> Max pooling, gap_enable -> Global Average Pooling
    //=======================================================================
    pooling_packed
    #(
        .WORD_W       (BITWIDTH),
        .ACC_W        (BITWIDTH*2+1),
        .MAX_ITER_CNT (BITWIDTH_POOLING_ITERATION),
        .AVG_ITER_CNT (BITWIDTH_GAP_ITERATION)
    )
    uut_pooling
    (
        .clk        (clk),
        .rst_n      (nrst),
        .enable_avg (gap_enable_reg),
        .enable_max (pooling_enable_reg),
        .valid_in   (pooling_valid_in),
        .max_iter   (pooling_iteration),
        .avg_iter   (gap_iteration),
        .data_in    (ReLU_out[BITWIDTH-1:0]),
        .valid_out  (valid_out_pooling),
        .data_out   (pooling_out)
    );

endmodule
