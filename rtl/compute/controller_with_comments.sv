//==========================================================================================
// ResNet-20 FPGA Controller ver.6 (2026.12.06) 100MHz 동작 기준
//==========================================================================================
// AXI 명령에 따라 BRAM 데이터 수신, Core 입력 순서, 결과 출력을 제어
// Controller의 곱셈기는 MAC 연산용이 아니라 데이터 개수와 반복 횟수 계산용
//
// BRAM_*_CAPACITY는 메모리 Tile 수가 아닌 주소 비트 수
// 실제 메모리 깊이는 2^주소 비트 수로 결정
// 읽는 순서: ① 모듈 포트 → ② 명령 레지스터 → ③ DECODE 산술 → ④ DMA
//       → ⑤ RUN 좌표 순회 → ⑥ 주소 생성 → ⑦ FSM → ⑧ BRAM 연결.
//==========================================================================================



// [SECTION 1] 모듈 선언 및 포트
// BRAM 주소폭은 상위 모듈에서 전달받으며 측정 설정은 Feature 14 / Kernel 16 / Bias 6
module controller #(
    parameter integer CONFIG_BITWIDTH            = 32,
    parameter integer CONFIG_DATA_BITWIDTH       = 6,

    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,

    parameter integer BRAM_FEATRE_CAPACITY       = 16,
    parameter integer BRAM_KERNEL_CAPACITY       = 16,
    parameter integer BRAM_BIAS_CAPACITY         = 6,

    parameter integer ADDR_BITWIDTH              = 3
)(
    // 클록, 리셋, 설정 명령
    input  wire                                  clk,
    input  wire                                  nrst,
    input  wire                                  cfg_enable,
    input  wire [CONFIG_BITWIDTH-1:0]            cfg,
    output wire [3:0]                            cfg_response,

    // Core에 전달할 연산 종류와 반복 횟수
    output reg                                   mac_enable,
    output wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,
    output reg                                   residual_enable,
    output reg                                   relu_enable,
    output reg                                   pooling_enable,
    output wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    output reg                                   gap_enable,
    output wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,

    output reg                                   in_enable,
    input  wire                                  out_enable,
    output reg                                   output_init_flag,

    // Feature Bank 선택과 Padding 처리
    output reg                                   is_fmem0_in,
    output reg                                   is_zero,
    output wire                                  is_feature_in,
    output wire                                  is_skip_connection,

    // AXI-Stream은 VALID와 READY가 모두 1일 때 한 원소를 전송
    // LAST는 해당 전송이 마지막 원소임을 표시
    input  wire                                  dma_feature_valid,
    output wire                                  dma_feature_ready,
    input  wire                                  dma_feature_last,
    input  wire                                  dma_kernel_valid,
    output wire                                  dma_kernel_ready,
    input  wire                                  dma_kernel_last,
    input  wire                                  dma_bias_valid,
    output wire                                  dma_bias_ready,
    input  wire                                  dma_bias_last,
    output wire                                  dma_result_valid,
    input  wire                                  dma_result_ready,
    output wire                                  dma_result_last,

    // BRAM별 Write Enable과 Read/Write 주소
    // Feature 0/1은 읽기와 쓰기를 번갈아 사용하는 Ping-Pong 구조
    output wire                                  fmem_wr_enable [0:1],
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_wr_addr   [0:1],
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_rd_addr   [0:1],

    output wire                                  kmem_wr_enable,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_rd_addr,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_wr_addr,

    output wire                                  bmem_wr_enable,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_rd_addr,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_wr_addr,

    output wire                                  rmem_wr_enable,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_rd_addr,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_wr_addr
);

// [SECTION 2] 명령 저장 및 상태 정의
// IDLE -> DECODE에서 명령을 해석한 뒤 입력, 연산, 출력 상태로 이동
// INPUT: IDLE -> DECODE -> IN_FEATURE -> IDLE
// MAC:   IDLE -> DECODE -> IN_KERNEL -> IN_BIAS -> RUN -> OUTPUT(선택) -> IDLE
// 기타:  IDLE -> DECODE -> RUN -> OUTPUT(선택) -> IDLE


typedef enum logic [7:0] {
    IDLE       = 8'b0000_0001,
    DECODE     = 8'b0000_0010,
    IN_FEATURE = 8'b0000_0100,
    IN_KERNEL  = 8'b0000_1000,
    IN_BIAS    = 8'b0001_0000,
    RUN        = 8'b0010_0000,
    OUTPUT     = 8'b0100_0000,
    ERROR      = 8'b1000_0000
} state_t;

// cstate: 현재 FSM 상태
// seen_command: 리셋 이후 명령 수신 여부
// after_skip: 이전 RUN의 Skip 여부를 기억해 Feature 크기와 Bank 갱신에 사용
state_t cstate;
reg seen_command, after_skip, input_command, output_command, skip_command;
reg stride_two, padding_one;
reg [CONFIG_BITWIDTH-1:0] command;

// 같은 cfg 필드도 INPUT과 MAC에서 의미가 달라 DECODE에서 구분해서 처리
wire [CONFIG_DATA_BITWIDTH-1:0] command_size     = command[15:10];
wire [CONFIG_DATA_BITWIDTH-1:0] command_channels = command[27:22];


// IDLE에서 cfg_enable이 들어온 클록에만 명령과 연산 플래그를 저장
// 다른 상태에서는 cfg 값이 바뀌어도 현재 명령을 유지
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        command         <= '0;
        input_command   <= 1'b0;
        output_command  <= 1'b0;
        skip_command    <= 1'b0;
        mac_enable      <= 1'b0;
        residual_enable <= 1'b0;
        relu_enable     <= 1'b0;
        pooling_enable  <= 1'b0;
        gap_enable      <= 1'b0;
    end else if (cstate == IDLE && cfg_enable) begin  // IDLE 상태에서 새 명령을 수락했을 때만 갱신
        command         <= cfg;  // 전체 설정 비트 저장
        input_command   <= cfg[0];  // cfg[0]: 새로운 Feature 입력
        output_command  <= cfg[1];  // cfg[1]: 결과를 DMA로 출력
        gap_enable      <= cfg[2];  // cfg[2]: Global Average Pooling
        pooling_enable  <= cfg[3];  // cfg[3]: Pooling
        relu_enable     <= cfg[4];  // cfg[4]: ReLU
        residual_enable <= cfg[5];  // cfg[5]: Residual/Shortcut 덧셈
        mac_enable      <= cfg[6];  // cfg[6]: MAC Convolution 수행
        skip_command    <= cfg[7];  // cfg[7]: Skip 명령 플래그
    end
end


// 소프트웨어가 확인하는 4비트 상태 응답
reg [3:0] response_code;
always @(*) begin
    case (cstate)
        IDLE:                                   response_code = seen_command ? 4'b0001 : 4'b0000;  // IDLE: 명령 전 0000, 적어도 한 번 수락 후 0001
        DECODE, IN_FEATURE, IN_KERNEL, IN_BIAS: response_code = 4'b0010;  // 설정 계산 및 DMA 적재 중: 0010
        RUN:                                    response_code = 4'b0100;  // 실제 Core에 입력 발행 중: 0100
        OUTPUT:                                 response_code = 4'b0110;  // 결과 스트림 출력 중: 0110
        default:                                response_code = 4'b1000;  // ERROR 또는 비정상 상태: 1000
    endcase
end
assign cfg_response = response_code;


// [SECTION 3] Feature / Kernel / Output 크기
// ctrl_*에는 실제 크기보다 1 작은 값을 저장
// 예: 너비 8 -> ctrl_fw = 7, 실제 너비는 ctrl_fw + 1
// 실제 크기가 64일 때도 표현하도록 계산은 7비트로 확장
// fw/fc: 입력 Feature 너비/채널, kw/kc: Kernel 너비/출력 채널
// ow/oc: 출력 Feature 너비/채널


reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_fw, ctrl_fc;
reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_kw, ctrl_kc;
reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_ow, ctrl_oc;

wire [6:0] feature_width  = {1'b0, ctrl_fw} + 7'd1;  // 실제 Feature 가로 길이 = ctrl_fw + 1
wire [6:0] feature_chans  = {1'b0, ctrl_fc} + 7'd1;  // 실제 입력 채널 수 = ctrl_fc + 1
wire [6:0] kernel_width   = {1'b0, ctrl_kw} + 7'd1;  // 실제 커널 한 변 길이
wire [6:0] output_width   = {1'b0, ctrl_ow} + 7'd1;  // 실제 출력 Feature 가로 길이
wire [6:0] output_chans   = {1'b0, ctrl_oc} + 7'd1;  // 실제 출력 채널 수
wire [6:0] kernel_chans   = {1'b0, ctrl_kc} + 7'd1;  // 실제 커널 출력 채널 수


// Skip 직후에는 이전 출력 크기를 바로 다음 입력 크기로 넘기지 않음
// after_skip으로 크기를 갱신할 시점을 구분
wire [7:0] next_input_w_m1 = after_skip ? {2'b00, ctrl_fw} : {2'b00, ctrl_ow};
wire [7:0] next_output_w_m1 =
    (next_input_w_m1 + (command[9] ? 8'd2 : 8'd0) -
     {2'b00, command_size}) >> command[8];


wire [7:0] conv_width_calc =  // Padding, Kernel 크기, Stride를 반영한 출력 너비 계산
    ({1'b0, feature_width} + (padding_one ? 8'd2 : 8'd0) -
     {1'b0, kernel_width}) >> stride_two;
wire [6:0] conv_width        = conv_width_calc[6:0];  // 출력 너비의 마지막 인덱스
wire [6:0] conv_output_width = conv_width + 7'd1;  // 실제 출력 가로 길이 = 마지막 인덱스 + 1


// [SECTION 4] DECODE 단계 제어
// DECODE는 FSM의 한 상태이며 내부에서 크기 계산 1회와 곱셈 8회를 순서대로 수행
// 곱셈 한 번은 입력 저장 1클록, 결과 저장 1클록으로 나눠 처리
// 정상적인 DECODE 과정은 총 17클록
localparam logic [3:0]
    DEC_DIMENSIONS = 4'd0,
    DEC_FEATURE_AREA = 4'd1,
    DEC_FEATURE_WORDS = 4'd2,
    DEC_KERNEL_AREA = 4'd3,
    DEC_TAPS = 4'd4,
    DEC_KERNEL_WORDS = 4'd5,
    DEC_OUTPUT_AREA = 4'd6,
    DEC_OUTPUT_WORDS = 4'd7,
    DEC_CONV_AREA = 4'd8;

reg [3:0] decode_step;
reg       decode_save;  // 0: 곱셈 입력 준비 단계, 1: 결과 저장 단계


// DECODE 진입 시 첫 단계부터 시작하고 상태를 벗어나면 단계 번호를 초기화
// <= 대입은 클록 이전 값을 기준으로 실행되므로 입력 저장과 결과 저장이 분리됨
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        decode_step <= DEC_DIMENSIONS;
        decode_save <= 1'b0;
    end else if (cstate != DECODE) begin
        decode_step <= DEC_DIMENSIONS;
        decode_save <= 1'b0;
    end else if (decode_step == DEC_DIMENSIONS) begin  // 크기 설정 완료 후 첫 곱셈 단계로 이동
        decode_step <= DEC_FEATURE_AREA;
    end else if (!decode_save) begin  // 곱셈 입력을 저장한 뒤 결과 저장 단계로 전환
        decode_save <= 1'b1;
    end else begin
        decode_save <= 1'b0;  // 다음 곱셈 준비 단계로 복귀
        if (decode_step != DEC_CONV_AREA)
            decode_step <= decode_step + 1'b1;
    end
end

// INPUT은 Feature 크기를 설정하고 MAC은 커널 및 출력 크기를 갱신
// 이전 Layer의 출력 크기는 다음 Layer의 입력 크기로 사용
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        ctrl_fw <= '0; ctrl_fc <= '0;
        ctrl_kw <= '0; ctrl_kc <= '0;
        ctrl_ow <= '0; ctrl_oc <= '0;
        stride_two <= 1'b0;
        padding_one <= 1'b0;
    end else if (cstate == DECODE && decode_step == DEC_DIMENSIONS) begin
        if (input_command) begin  // 새 Feature의 크기와 채널 수 저장
            ctrl_fw <= command_size;
            ctrl_fc <= command_channels;
            ctrl_ow <= command_size;
            ctrl_oc <= command_channels;
        end else begin
            if (!after_skip) begin  // 이전 출력 크기를 다음 입력 크기로 사용
                ctrl_fw <= ctrl_ow;
                ctrl_fc <= ctrl_oc;
            end
            if (mac_enable) begin  // 커널과 출력 크기 갱신
                ctrl_kw <= command_size;
                ctrl_kc <= command_channels;
                ctrl_ow <= gap_enable ? '0 : CONFIG_DATA_BITWIDTH'(next_output_w_m1);  // GAP 결과 공간 너비는 1
                ctrl_oc <= command_channels;
                stride_two <= command[8];  // 0: Stride 1, 1: Stride 2
                padding_one <= command[9];  // 0: Padding 없음, 1: 1픽셀
            end
        end
    end
end


// [SECTION 5] 단어 수 계산과 공유 곱셈기
// Core의 MAC 계산과 무관하며 DMA 전송 길이와 RUN 반복 횟수를 계산
// 곱셈기를 하나만 사용하고 DECODE 단계마다 두 입력을 바꿔 재사용
// feature_area    = FW * FW
// feature_words   = feature_area * 입력 채널 수
// kernel_area     = KW * KW
// taps_per_output = kernel_area * 입력 채널 수
// kernel_words    = taps_per_output * 출력 채널 수
// output_area     = OW * OW
// output_words    = output_area * 출력 채널 수
// conv_area       = Convolution 출력 너비 * Convolution 출력 너비


reg [12:0] feature_area, kernel_area, output_area, conv_area;  // 한 채널의 가로 × 세로 크기
reg [18:0] feature_words, output_words, taps_per_output;  // 데이터 개수와 출력당 MAC 횟수
reg [24:0] kernel_words;  // Kernel 전체 원소 개수: 최대 25비트

// multiply_a/b는 레지스터에 저장된 값, next_multiply_a/b는 조합 논리로 선택한 값
reg [18:0] multiply_a, next_multiply_a;
reg [6:0]  multiply_b, next_multiply_b;


// 현재 DECODE 단계에 따라 곱셈 입력 두 개를 선택
// 기본값을 먼저 지정해 조합 논리에 Latch가 생기지 않도록 처리
always @(*) begin
    next_multiply_a = 19'd0;
    next_multiply_b = 7'd0;
    case (decode_step)
        DEC_FEATURE_AREA:  begin next_multiply_a = feature_width;     next_multiply_b = feature_width;  end  // FW × FW = Feature의 픽셀 면적
        DEC_FEATURE_WORDS: begin next_multiply_a = feature_area;      next_multiply_b = feature_chans;  end  // 픽셀 면적 × 입력 채널 수
        DEC_KERNEL_AREA:   begin next_multiply_a = kernel_width;      next_multiply_b = kernel_width;   end  // KW × KW = Kernel의 픽셀 면적
        DEC_TAPS:          begin next_multiply_a = kernel_area;       next_multiply_b = feature_chans;  end  // Kernel 면적 × 입력 채널 수 = 출력 1개당 MAC 개수
        DEC_KERNEL_WORDS:  begin next_multiply_a = taps_per_output;   next_multiply_b = kernel_chans;   end  // MAC tap 수 × 출력 채널 수 = 전체 Kernel 데이터 수
        DEC_OUTPUT_AREA:   begin next_multiply_a = output_width;      next_multiply_b = output_width;   end  // OW × OW = 출력 픽셀 면적
        DEC_OUTPUT_WORDS:  begin next_multiply_a = output_area;       next_multiply_b = output_chans;   end  // 출력 픽셀 면적 × 출력 채널 수
        DEC_CONV_AREA:     begin next_multiply_a = conv_output_width; next_multiply_b = conv_output_width; end  // Convolution 중간 출력 면적(GAP 관련)
        default: ;
    endcase
end

// 먼저 곱셈 입력을 레지스터에 저장
// 입력 선택 회로와 DSP 연산을 서로 다른 클록 경로로 나눠 Setup Timing 개선
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        multiply_a <= 0;
        multiply_b <= 0;
    end else if (cstate == DECODE &&
                 decode_step != DEC_DIMENSIONS && !decode_save) begin
        multiply_a <= next_multiply_a;
        multiply_b <= next_multiply_b;
    end
end

wire [25:0] multiply_result = multiply_a * multiply_b;  // 19비트 × 7비트 공유 곱셈기

// 결과 저장 단계에서 해당 계산 결과만 갱신
// feature_area 등 앞 단계 결과는 다음 단계 계산에 재사용
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        feature_area    <= 0;
        feature_words   <= 0;
        kernel_area     <= 0;
        taps_per_output <= 0;
        kernel_words    <= 0;
        output_area     <= 0;
        output_words    <= 0;
        conv_area       <= 0;
    end else if (cstate == DECODE && decode_save) begin
        case (decode_step)
            DEC_FEATURE_AREA:  feature_area    <= multiply_result[12:0];  // Feature 한 채널의 픽셀 수
            DEC_FEATURE_WORDS: feature_words   <= multiply_result[18:0];  // 전체 Feature 원소 수
            DEC_KERNEL_AREA:   kernel_area     <= multiply_result[12:0];  // Kernel 한 장의 원소 수
            DEC_TAPS:          taps_per_output <= multiply_result[18:0];  // 출력 하나에 필요한 MAC 횟수
            DEC_KERNEL_WORDS:  kernel_words    <= multiply_result[24:0];  // Kernel 전체 원소 수
            DEC_OUTPUT_AREA:   output_area     <= multiply_result[12:0];  // 출력 한 채널의 픽셀 수
            DEC_OUTPUT_WORDS:  output_words    <= mac_enable ?  // GAP은 채널당 1개, 비MAC은 입력 개수 그대로 사용
                                         (gap_enable ? {12'd0, output_chans} : multiply_result[18:0]) :
                                         feature_words;
            DEC_CONV_AREA:     conv_area       <= multiply_result[12:0];  // GAP 이전 Convolution 출력 면적
            default: ;
        endcase
    end
end

// Core에 전달할 반복 횟수 및 연산 플래그
assign mac_iteration      = BITWIDTH_MAC_ITERATION'(taps_per_output);  // 출력 하나의 MAC 횟수
assign pooling_iteration  = BITWIDTH_POOLING_ITERATION'(1);  // Pooling 반복 횟수는 현재 1로 고정
assign gap_iteration      = BITWIDTH_GAP_ITERATION'(conv_area);  // GAP 대상 영역의 원소 수
assign is_feature_in      = input_command && (cstate == IN_FEATURE);  // IN_FEATURE 동안 INPUT 명령이면 1
assign is_skip_connection = residual_enable;  // Residual 연산 활성화 플래그를 그대로 전달


// [SECTION 6] DMA Handshake와 전송 카운터
// READY는 해당 데이터 수신 상태에서만 1
// 카운터는 VALID와 READY가 동시에 1인 클록에만 증가

assign dma_feature_ready = (cstate == IN_FEATURE);
assign dma_kernel_ready  = (cstate == IN_KERNEL);
assign dma_bias_ready    = (cstate == IN_BIAS);

wire take_feature = dma_feature_valid && dma_feature_ready;  // Feature 입력 1개를 실제로 받은 클록
wire take_kernel  = dma_kernel_valid  && dma_kernel_ready;  // Kernel 입력 1개를 실제로 받은 클록
wire take_bias    = dma_bias_valid    && dma_bias_ready;  // Bias 입력 1개를 실제로 받은 클록
wire take_result  = dma_result_valid  && dma_result_ready;  // 결과 출력 1개가 실제로 수신 측에 전달된 클록

reg [18:0] cnt_feature, cnt_output, cnt_dma_output;  // 입력 Feature, Core 결과, DMA 출력 진행 횟수
reg [24:0] cnt_kernel;  // 입력받은 Kernel 원소 개수
reg [6:0]  cnt_bias;  // 입력받은 Bias 원소 개수
reg issue_done;  // RUN에서 마지막 입력 발행을 완료했는지 기억
wire issue_core = (cstate == RUN) && !issue_done;  // 아직 마지막 입력을 발행하지 않은 RUN 클록만 Core 입력 발행


// 동기식 BRAM 읽기 지연 때문에 OUTPUT 시작 시 2클록을 준비에 사용
// cnt_dma_output이 2가 된 뒤부터 결과 VALID를 올림
assign dma_result_valid = (cstate == OUTPUT) &&
                          (cnt_dma_output >= 19'd2) &&
                          (cnt_dma_output < output_words + 19'd2);  // 파이프라인 첫 2클록 제외, 예상 총 출력 개수 안에서만 유효
assign dma_result_last  = dma_result_valid &&
                          (cnt_dma_output == output_words + 19'd1);  // 2클록 지연을 반영한 마지막 전송 위치


// 각 카운터는 해당 상태에서만 진행하고 다른 상태에서는 0으로 초기화
// Core 출력은 out_enable이 1인 클록에만 개수를 증가
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        cnt_feature    <= 0;
        cnt_kernel     <= 0;
        cnt_bias       <= 0;
        cnt_output     <= 0;
        cnt_dma_output <= 0;
    end else begin
        if (cstate != IN_FEATURE) cnt_feature <= 0;
        else if (take_feature)    cnt_feature <= cnt_feature + 1'b1;  // Feature 전송 성공 시 증가

        if (cstate != IN_KERNEL)  cnt_kernel <= 0;
        else if (take_kernel)     cnt_kernel <= cnt_kernel + 1'b1;  // Kernel 전송 성공 시 증가

        if (cstate != IN_BIAS)    cnt_bias <= 0;
        else if (take_bias)       cnt_bias <= cnt_bias + 1'b1;  // Bias 전송 성공 시 증가

        if (cstate != RUN)        cnt_output <= 0;
        else if (out_enable)      cnt_output <= cnt_output + 1'b1;  // Core 출력마다 증가

        if (cstate != OUTPUT)     cnt_dma_output <= 0;
        else if (cnt_dma_output < 2 || take_result)  // 처음 2클록 또는 실제 전송 때만 진행
                                   cnt_dma_output <= cnt_dma_output + 1'b1;
    end
end


// [SECTION 7] RUN의 Feature / Kernel 순회
// MAC 모드 순서: tap_x -> tap_y -> 입력 채널 -> 출력 x -> 출력 y -> 출력 채널
// 안쪽 카운터가 끝날 때만 바깥쪽 카운터가 1 증가


reg [CONFIG_DATA_BITWIDTH-1:0] out_x, out_y, in_ch;  // 출력 x/y 좌표와 현재 입력 채널 (각 0~63)
reg [CONFIG_DATA_BITWIDTH-1:0] tap_x, tap_y, out_ch;  // Kernel x/y 위치와 현재 출력 채널

wire end_tap_x = (tap_x == ctrl_kw);  // Kernel 가로 마지막 위치
wire end_tap_y = (tap_y == ctrl_kw);  // Kernel 세로 마지막 위치
wire end_in_ch = (in_ch == ctrl_fc);  // 마지막 입력 채널
wire end_out_x = ({1'b0, out_x} == conv_width);  // 마지막 출력 x
wire end_out_y = ({1'b0, out_y} == conv_width);  // 마지막 출력 y

wire step_tap_y  = end_tap_x;  // tap_x를 한 번 순회하면 tap_y를 +1
wire step_in_ch  = step_tap_y && end_tap_y;  // kernel x/y가 모두 끝나야 입력 채널을 +1
wire step_out_x  = step_in_ch && end_in_ch;  // 입력 채널까지 끝나야 출력 x를 +1
wire step_out_y  = step_out_x && end_out_x;  // 출력 x도 끝나야 출력 y를 +1
wire step_out_ch = step_out_y && end_out_y;  // 출력 공간 전체 순회 후 출력 채널 증가

wire last_mac_input  = step_out_ch && (out_ch == ctrl_oc);  // MAC의 최종 입력을 발행하는 순간
wire last_skip_input = (out_x == ctrl_fw) &&  // 비MAC 경로의 마지막 Feature 원소 여부
                       (out_y == ctrl_fw) && (in_ch == ctrl_fc);


// issue_done은 마지막 Core 입력을 보냈다는 뜻
// 마지막 입력 뒤에도 출력이 남을 수 있어 cnt_output까지 확인한 후 RUN 종료
always @(posedge clk or negedge nrst) begin
    if (!nrst) issue_done <= 1'b0;
    else if (cstate != RUN) issue_done <= 1'b0;
    else if (issue_core && (mac_enable ? last_mac_input : last_skip_input))
        issue_done <= 1'b1;
end

// 각 좌표는 가장 안쪽 순서부터 끝 조건에 따라 갱신
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        out_x <= 0; out_y <= 0; in_ch <= 0;
        tap_x <= 0; tap_y <= 0; out_ch <= 0;
    end else if (cstate != RUN) begin
        out_x <= 0; out_y <= 0; in_ch <= 0;
        tap_x <= 0; tap_y <= 0; out_ch <= 0;
    end else if (issue_core) begin
        if (mac_enable) begin  // MAC 수행: 6중 루프 순회
            if (end_tap_x) tap_x <= 0;  // Kernel x가 끝나면 0으로 돌아가 다음 y를 준비
            else           tap_x <= tap_x + 1'b1;

            if (step_tap_y) begin
                if (end_tap_y) tap_y <= 0;
                else           tap_y <= tap_y + 1'b1;
            end
            if (step_in_ch) begin  // Kernel x/y를 모두 훑은 뒤 다음 입력 채널
                if (end_in_ch) in_ch <= 0;
                else           in_ch <= in_ch + 1'b1;
            end
            if (step_out_x) begin  // 모든 입력 채널 완료 후 출력 x 위치 전진
                if (end_out_x) out_x <= 0;
                else           out_x <= out_x + 1'b1;
            end
            if (step_out_y) begin  // 출력 행 마지막 x를 지나면 다음 y
                if (end_out_y) out_y <= 0;
                else           out_y <= out_y + 1'b1;
            end
            if (step_out_ch) begin  // 출력 공간 전체 완료 후 다음 출력 채널
                if (out_ch == ctrl_oc) out_ch <= 0;
                else                    out_ch <= out_ch + 1'b1;
            end
        end else begin  // MAC을 거치지 않는 경로: Feature x/y/채널만 순차 순회
            if (out_x == ctrl_fw) begin
                out_x <= 0;
                if (out_y == ctrl_fw) begin
                    out_y <= 0;
                    if (in_ch == ctrl_fc) in_ch <= 0;
                    else                   in_ch <= in_ch + 1'b1;
                end else out_y <= out_y + 1'b1;
            end else out_x <= out_x + 1'b1;
        end
    end
end


// [SECTION 8] BRAM 선형 주소 카운터
// 좌표마다 곱셈하지 않고 시작 주소와 순차 증가값을 사용
// feature_channel_base: 현재 입력 Feature 채널의 시작 주소
// kernel_channel_base:  현재 출력 채널에 해당하는 Kernel 시작 주소
// kernel_linear_addr:   현재 읽을 Kernel 주소
// residual_linear_addr: Residual 데이터 읽기 주소

reg [BRAM_FEATRE_CAPACITY-1:0] feature_channel_base;
reg [BRAM_KERNEL_CAPACITY-1:0] kernel_channel_base, kernel_linear_addr;
reg [BRAM_FEATRE_CAPACITY-1:0] residual_linear_addr;

wire end_skip_channel = (out_x == ctrl_fw) && (out_y == ctrl_fw);  // 비MAC 패스에서 한 입력 채널의 마지막 픽셀인가

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        feature_channel_base <= 0;
        kernel_channel_base  <= 0;
        kernel_linear_addr   <= 0;
        residual_linear_addr <= 0;
    end else if (cstate != RUN) begin
        feature_channel_base <= 0;
        kernel_channel_base  <= 0;
        kernel_linear_addr   <= 0;
        residual_linear_addr <= 0;
    end else if (issue_core) begin  // Core 입력을 실제 발행하는 RUN 클록에서만 커서 갱신
        if (mac_enable) begin
            if (step_in_ch) begin
                if (end_in_ch) feature_channel_base <= 0;  // 다음 입력 채널로 넘어가면 Feature 기반 주소를 면적만큼 이동
                else feature_channel_base <= feature_channel_base + {6'd0, feature_area};
            end
            if (step_out_ch) begin  // 출력 채널 교체 시 다음 Kernel 블록 시작주소로 이동
                kernel_channel_base <= kernel_channel_base + {6'd0, taps_per_output};
                kernel_linear_addr  <= kernel_channel_base + {6'd0, taps_per_output};
            end else if (step_out_x) begin  // 같은 출력 채널에서 새 출력 pixel 시작 시 Kernel 주소를 처음으로
                kernel_linear_addr <= kernel_channel_base;
            end else begin  // 일반적인 tap 진행에서는 Kernel 주소를 +1
                kernel_linear_addr <= kernel_linear_addr + 1'b1;
            end
            if (step_out_x)  // 출력 x를 넘길 때 Residual 선형 주소 +1
                residual_linear_addr <= residual_linear_addr + 1'b1;
        end else if (end_skip_channel) begin  // 비MAC 모드에서 입력 채널 한 장을 마치면 다음 채널로 이동
            if (end_in_ch) feature_channel_base <= 0;
            else feature_channel_base <= feature_channel_base + {6'd0, feature_area};
        end
    end
end


// Core 출력은 BRAM에 순서대로 저장하므로 쓰기 주소는 카운터 하나로 관리
// v6에서는 별도의 출력 x/y/채널 쓰기 카운터를 사용하지 않음
reg [BRAM_FEATRE_CAPACITY-1:0] write_linear_addr;
wire run_complete = (cstate == RUN) && issue_done &&  // Core가 마지막 입력 발행을 끝냈고 기대한 출력 수를 모두 받았는가
                    (cnt_output >= output_words);
wire advance_write = (cstate == RUN && out_enable) ||  // RUN 쓰기 또는 OUTPUT 읽기 포인터 진행 조건
                     (cstate == OUTPUT && (cnt_dma_output == 0 || take_result));

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        write_linear_addr <= 0;
    end else if (cstate != RUN && cstate != OUTPUT) begin
        write_linear_addr <= 0;
    end else if (run_complete) begin  // RUN 결과가 완성되면 0번지부터 DMA 출력을 준비
        write_linear_addr <= 0;
    end else if (advance_write) begin
        if (cstate == OUTPUT &&  // 마지막 주소 처리 후 0으로 복귀
            (output_words == 19'd1 || cnt_dma_output == output_words))
            write_linear_addr <= 0;
        else
            write_linear_addr <= write_linear_addr + 1'b1;
    end
end


// [SECTION 9] 행 오프셋을 이용한 Feature 읽기 주소
// 일반 계산: 채널 시작 주소 + y * Feature 너비 + x
// 행이 바뀔 때 row_size만 더해 매 클록 y * 너비 곱셈을 피함
// output_row_offset: 현재 Kernel 창 시작 행의 오프셋
// read_row_offset:   현재 tap_y를 포함한 읽기 행의 오프셋
// Padding으로 음수 행이 필요하므로 signed 값 사용

reg signed [15:0] output_row_offset;
reg signed [15:0] read_row_offset;

wire signed [15:0] row_size = $signed({9'd0, feature_width});  // Feature 1행 길이 (signed 16bit로 확장)
wire signed [15:0] row_step = stride_two ? (row_size <<< 1) : row_size;  // Stride=2면 다음 출력 행까지 Feature 2행을 이동
wire signed [15:0] first_row_offset =  // 상단 Padding=1이라면 커널 창의 처음 행은 -1행
    (mac_enable && padding_one) ? -row_size : 16'sd0;

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        output_row_offset <= 0;
        read_row_offset   <= 0;
    end else if (cstate != RUN) begin
        output_row_offset <= first_row_offset;  // RUN 바깥에서는 첫 번째 창 위치로 준비
        read_row_offset   <= first_row_offset;
    end else if (issue_core) begin
        if (mac_enable) begin
            if (step_in_ch) begin  // 입력 채널의 마지막 Tap을 처리했을 때

                if (step_out_y) begin  // 출력 y가 변할 때 다음 커널 창 시작 행으로 갱신
                    if (end_out_y) begin
                        output_row_offset <= first_row_offset;
                        read_row_offset   <= first_row_offset;
                    end else begin
                        output_row_offset <= output_row_offset + row_step;
                        read_row_offset   <= output_row_offset + row_step;
                    end
                end else begin
                    read_row_offset <= output_row_offset;
                end
            end else if (step_tap_y) begin  // 커널 tap_y가 다음 행으로 갈 때 Feature 1행 이동
                read_row_offset <= read_row_offset + row_size;
            end
        end else if (out_x == ctrl_fw) begin  // 비MAC 모드에서는 입력 행이 바뀌는 순간만 오프셋 진행

            if (out_y == ctrl_fw)
                read_row_offset <= 0;
            else
                read_row_offset <= read_row_offset + row_size;
        end
    end
end


// [SECTION 10] Stride / Padding과 Core 입력 유효 신호
// source_x/y는 출력 좌표를 실제 입력 Feature 좌표로 바꾼 값
// 계산된 좌표가 Feature 밖이면 해당 입력은 Padding 0으로 처리
wire signed [8:0] source_x =  // 출력 x 위치를 Feature 입력 x 좌표로 변환
    ($signed({3'b000, out_x}) <<< stride_two) +
     $signed({3'b000, tap_x}) - $signed({8'b0, padding_one});
wire signed [8:0] source_y =  // 출력 y 위치를 Feature 입력 y 좌표로 변환
    ($signed({3'b000, out_y}) <<< stride_two) +
     $signed({3'b000, tap_y}) - $signed({8'b0, padding_one});
wire padded_input = (source_x < 0) || (source_y < 0) ||  // 커널 창이 Feature 바깥을 벗어났는지 검사
                    (source_x >= $signed({2'b00, feature_width})) ||
                    (source_y >= $signed({2'b00, feature_width}));

wire [6:0] read_x = mac_enable ? source_x[6:0] : {1'b0, out_x};  // MAC이면 계산한 source_x, 아니면 순차 out_x
wire [18:0] input_address = (mac_enable && padded_input) ? 19'd0 :  // 채널 시작 주소 + 행 오프셋 + x, Padding 영역이면 0
    feature_channel_base + {{3{read_row_offset[15]}}, read_row_offset} +
    {12'd0, read_x};

wire [18:0] output_read_address = write_linear_addr +  // 출력 전송 시 다음 BRAM 읽기 주소를 미리 준비
    ((cstate == OUTPUT && take_result) ? 19'd1 : 19'd0);


// BRAM 읽기 주소와 Core 입력 유효 신호의 클록을 맞추기 위해 한 번 등록
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        in_enable <= 1'b0;
        is_zero   <= 1'b0;
    end else begin
        in_enable <= issue_core;  // 이번 RUN 클록에 Core 입력을 발행했는지 1클록 등록
        is_zero   <= issue_core && mac_enable && padded_input;  // 이번 입력이 Feature 외부 Padding 영역인지 1클록 등록
    end
end

always @(*) begin
    output_init_flag = (cstate == OUTPUT) && (cnt_dma_output < 2);  // OUTPUT 시작 2클록 동안 출력 초기화/워밍업 신호
end


// [SECTION 11] FSM 상태 전이
// 데이터 수신 중에는 TLAST가 예상한 마지막 원소에 오는지 확인
// RUN 종료는 마지막 입력 발행과 모든 출력 수신이 끝난 뒤에 수행
// ERROR 상태는 리셋 전까지 유지
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        cstate       <= IDLE;
        seen_command <= 1'b0;
        after_skip   <= 1'b0;
        is_fmem0_in  <= 1'b1;  // 첫 Feature bank 선택 신호 초기값
    end else begin
        case (cstate)
            IDLE: if (cfg_enable) begin  // IDLE에서 cfg_enable을 감지하면 명령 수락 후 DECODE
                seen_command <= 1'b1;
                if (cfg[0]) after_skip <= 1'b0;  // 새 INPUT 명령이면 이전 Skip 이력 초기화
                cstate <= DECODE;
            end

            DECODE: if (decode_step == DEC_CONV_AREA && decode_save) begin  // DECODE 마지막 계산 저장 클록에서 다음 상태로 전환
                if (!after_skip) is_fmem0_in <= ~is_fmem0_in;  // Skip 직후가 아니면 ping-pong bank 선택을 반전
                if (input_command) cstate <= IN_FEATURE;  // INPUT이면 Feature 수신 단계
                else if (mac_enable) cstate <= IN_KERNEL;  // MAC이면 Kernel 수신 후 Bias 수신/연산
                else cstate <= RUN;  // 그 외 명령은 RUN으로
            end

            IN_FEATURE: if (take_feature) begin
                if (dma_feature_last != (cnt_feature == feature_words - 1'b1))  // Feature LAST와 예상 길이가 다르면 프로토콜 오류
                    cstate <= ERROR;
                else if (dma_feature_last) cstate <= IDLE;
            end

            IN_KERNEL: if (take_kernel) begin
                if (dma_kernel_last != (cnt_kernel == kernel_words - 1'b1))  // Kernel LAST 위치가 예상한 전체 Kernel word 수와 일치해야 함
                    cstate <= ERROR;
                else if (dma_kernel_last) cstate <= IN_BIAS;
            end

            IN_BIAS: if (take_bias) begin
                if (dma_bias_last != (cnt_bias == kernel_chans - 1'b1))  // Bias LAST 위치 = 출력 채널 수 마지막 원소
                    cstate <= ERROR;
                else if (dma_bias_last) cstate <= RUN;
            end

            RUN: if (run_complete) begin  // Core 출력 수까지 모두 받은 경우에만 RUN 종료
                after_skip <= skip_command;
                cstate <= output_command ? OUTPUT : IDLE;  // 명령의 OUTPUT bit에 따라 전송하거나 IDLE 복귀
            end

            OUTPUT: if (take_result && cnt_dma_output == output_words + 19'd1)  // 최종 결과 Handshake 완료 후 IDLE
                cstate <= IDLE;

            ERROR: cstate <= ERROR;  // ERROR에서는 Reset 전까지 대기
            default: cstate <= ERROR;
        endcase
    end
end


// [SECTION 12] BRAM Enable 및 주소 연결
// DMA 입력은 수신 카운터 주소로 쓰고 Core 출력은 write_linear_addr로 저장
// Feature 0/1에 같은 주소를 전달하고 Write Enable로 실제 Bank를 선택
// 이 모듈에서는 주소와 Enable만 만들며 데이터 연결은 상위 모듈에서 처리
wire loading_feature = (cstate == IN_FEATURE) && take_feature;  // Feature 입력 스트림을 수신해 BRAM에 기록할 때
wire saving_feature  = (cstate == RUN) && !input_command && out_enable;  // Core 결과를 Feature BRAM에 저장할 때

assign fmem_wr_enable[0] = (!is_fmem0_in) && (loading_feature || saving_feature);  // Feature bank0의 Write Enable 선택
assign fmem_wr_enable[1] = ( is_fmem0_in) && (loading_feature || saving_feature);  // Feature bank1의 Write Enable 선택

// 두 Feature Bank가 같은 주소를 사용하고 Write Enable만 다르게 설정
wire [BRAM_FEATRE_CAPACITY-1:0] feature_write_address =  // INPUT이면 DMA 수신 인덱스, 그 외 RUN이면 선형 출력 주소
    BRAM_FEATRE_CAPACITY'(cstate == IN_FEATURE ? cnt_feature : write_linear_addr);
wire [BRAM_FEATRE_CAPACITY-1:0] feature_read_address =  // OUTPUT이면 출력 읽기 주소, 그 외 Core 입력 Feature 주소
    BRAM_FEATRE_CAPACITY'(cstate == OUTPUT ? output_read_address : input_address);

assign fmem_wr_addr[0] = feature_write_address;
assign fmem_wr_addr[1] = feature_write_address;
assign fmem_rd_addr[0] = feature_read_address;
assign fmem_rd_addr[1] = feature_read_address;

assign kmem_wr_enable = take_kernel;  // 정상 Kernel 입력 Handshake 때만 기록
assign kmem_wr_addr   = BRAM_KERNEL_CAPACITY'(cnt_kernel);  // Kernel 입력은 DMA 수신 순서대로 기록
assign kmem_rd_addr   = BRAM_KERNEL_CAPACITY'(kernel_linear_addr);  // MAC RUN에서 현재 Kernel 원소 읽기

assign bmem_wr_enable = take_bias;  // 정상 Bias 입력 Handshake 때만 기록
assign bmem_wr_addr   = BRAM_BIAS_CAPACITY'(cnt_bias);
assign bmem_rd_addr   = BRAM_BIAS_CAPACITY'(out_ch);  // Bias 읽기는 현재 출력 채널 인덱스를 사용

assign rmem_wr_enable = (cstate == RUN) && skip_command && out_enable;  // Skip 명령의 RUN 결과를 Residual BRAM에 저장
assign rmem_wr_addr   = BRAM_FEATRE_CAPACITY'(write_linear_addr);  // Residual 쓰기는 순차 출력 주소
assign rmem_rd_addr   = BRAM_FEATRE_CAPACITY'(residual_linear_addr);  // Residual 읽기는 전용 선형 주소
endmodule
