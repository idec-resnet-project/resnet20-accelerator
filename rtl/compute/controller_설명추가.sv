// =============================================================================
// ResNet-20 FPGA Controller ver.6
// =============================================================================
// 목적: AXI 설정 명령을 받아 Feature/Kernel/Bias를 BRAM에 적재하고,
//       Core의 연산 순서·BRAM 주소·결과 출력을 제어한다.
// 중요: Controller는 MAC 계산 자체를 수행하지 않음 
// DECODE에서 사용하는 곱셈기는 '필요 원소 수 / 반복 횟수'를 미리 계산하는 제어용 DSP이다.
//
// 읽는 순서: ① 모듈 포트 → ② 명령 레지스터 → ③ DECODE 산술 → ④ DMA
//          → ⑤ RUN 좌표 순회 → ⑥ 주소 생성 → ⑦ FSM → ⑧ BRAM 연결.

//   wire       : 조합 논리로 계산/연결되는 신호
//   reg/logic  : always 블록에서 대입할 수 있는 변수 (반드시 FF라는 뜻은 아님)
//   assign     : 우변의 현재 값에 따라 즉시(조합적으로) 좌변이 결정됨

// 메모리 용량 파라미터 주의: BRAM_*_CAPACITY는 실제 Tile 수가 아니라 '주소 비트 수'
// (깊이는 2 ** 주소비트수)
// =============================================================================




// [SECTION A] 모듈 선언/파라미터/입출력
// #(...)는 인스턴스마다 조정 가능한 상수이며, 상위 모듈에서 값을 넘길 수 있다.
// 현재 구현 측정 조건의 유효 주소폭: Feature=14, Kernel=16, Bias=6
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
    // 기본 클록과 설정 명령
    input  wire                                  clk,
    input  wire                                  nrst,
    input  wire                                  cfg_enable,
    input  wire [CONFIG_BITWIDTH-1:0]            cfg,
    output wire [3:0]                            cfg_response,

    // Core 제어 - 수행할 연산 종류, 반복 횟수, 입력/출력 유효 신호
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

    // Feature bank 선택/패딩 처리
    output reg                                   is_fmem0_in,
    output reg                                   is_zero,
    output wire                                  is_feature_in,
    output wire                                  is_skip_connection,
    
    // DMA/AXI-Stream Handshaking: VALID와 READY가 동시에 1이면 1 beat 전송
    // LAST 신호는 '이번에 전송된 beat가 마지막'을 뜻함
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

    //각 BRAM의 Write Enable과 Read/Write 주소
    // fmem은 ping-pong buffer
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

// [SECTION B] 명령 수락 / FSM 상태 정의
// 이 파일은 8개 상태를 사용한다. 각 비트를 하나씩 켠 One-Hot encoding 방식
//   INPUT 명령: IDLE -> DECODE -> IN_FEATURE -> IDLE
//   MAC 명령:   IDLE -> DECODE -> IN_KERNEL -> IN_BIAS -> RUN -> (필요 시 OUTPUT) -> IDLE
//   일반 패스 명령 :  IDLE -> DECODE -> RUN -> (필요 시 OUTPUT) -> IDLE




// 1. Command and state ---------------------------------------------------------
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

// cstate는 현재 상태를 저장한 register
// seen_command: 명령을 한 번이라도 받은 이력 (Reset 시에만 0으로 복귀)
// after_skip: 직전 RUN이 Skip 명령이었는지 기억하여 다음 Feature bank/크기 갱신에 활용
state_t cstate;
reg seen_command, after_skip, input_command, output_command, skip_command;
reg stride_two, padding_one;
reg [CONFIG_BITWIDTH-1:0] command;

// cfg[15:10]과 cfg[27:22]의 의미는 명령 종류에 따라 달라진다.
// 해석은 DECODE에서 이뤄지므로 여기서는 비트만 분리해 둔다.
wire [CONFIG_DATA_BITWIDTH-1:0] command_size     = command[15:10];
wire [CONFIG_DATA_BITWIDTH-1:0] command_channels = command[27:22];


// cfg는 오직 IDLE && cfg_enable이 참인 클록에 저장한다.
// 다른 상태에서는 '새 cfg'가 포트에 들어와도 이미 저장한 command를 유지한다.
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


// 외부 소프트웨어가 읽는 4비트 상태 응답.
// case에 나열되지 않은 상태는 기본값(오류 코드)로 처리한다.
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


// [SECTION C] Feature / Kernel / Output의 크기 정보
// ctrl_*는 '실제 크기 - 1'을 6비트로 저장한다. (ex. Feature Width=8 -> ctrl_fw=7. 저장 공간: 0~63, 실제 크기: 1~64)
// +1을 하는 7비트 표현은 크기 64가 0으로 overflow하지 않게 위해 설정한 것
// fw=Feature width-1, fc=Feature input channels-1
// kw=Kernel width-1, kc=Kernel output channels-1
// ow=Output width-1, oc=Output channels-1


reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_fw, ctrl_fc;
reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_kw, ctrl_kc;
reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_ow, ctrl_oc;

wire [6:0] feature_width  = {1'b0, ctrl_fw} + 7'd1;  // 실제 Feature 가로 길이 = ctrl_fw + 1
wire [6:0] feature_chans  = {1'b0, ctrl_fc} + 7'd1;  // 실제 입력 채널 수 = ctrl_fc + 1
wire [6:0] kernel_width   = {1'b0, ctrl_kw} + 7'd1;  // 실제 커널 한 변 길이
wire [6:0] output_width   = {1'b0, ctrl_ow} + 7'd1;  // 실제 출력 Feature 가로 길이
wire [6:0] output_chans   = {1'b0, ctrl_oc} + 7'd1;  // 실제 출력 채널 수
wire [6:0] kernel_chans   = {1'b0, ctrl_kc} + 7'd1;  // 실제 커널 출력 채널 수



// SKIP_CONV 뒤에 다음 명령을 처리할 때는 메인 경로의 Feature 크기
// 갱신 타이밍이 일반 Convolution과 달라서 after_skip을 확인한다.
wire [7:0] next_input_w_m1 = after_skip ? {2'b00, ctrl_fw} : {2'b00, ctrl_ow};
wire [7:0] next_output_w_m1 =
    (next_input_w_m1 + (command[9] ? 8'd2 : 8'd0) -
     {2'b00, command_size}) >> command[8];


wire [7:0] conv_width_calc =  // MAC 전후 공간 크기 계산용. +padding -kernel 후 stride 적용
    ({1'b0, feature_width} + (padding_one ? 8'd2 : 8'd0) -
     {1'b0, kernel_width}) >> stride_two;
wire [6:0] conv_width        = conv_width_calc[6:0]; // convolution width - 1  // 0부터 세는 출력 가로 최대 인덱스
wire [6:0] conv_output_width = conv_width + 7'd1;  // 실제 출력 가로 길이 = 마지막 인덱스 + 1




// [SECTION D] DECODE pipeline 설명

// 이 9개 상수는 DECODE라는 한 상태 안에서 수행할 계산 순서를 정의한 것 (FSM의 8state와는 별개)
//  DIMENSIONS는 크기 레지스터 갱신 단계(1클록).
//   나머지 8개 계산 각각: 입력값 레지스터에 저장(1클록) -> 곱셈 결과를 레지스터에 저장(1클록).
// DECODE 내부 작업은 정상 경로에서 1+8*2=17클록 걸린다. (곱셈기 1개를 공유하므로 8번 반복)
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

reg [3:0] decode_step;  // 현재 DECODE에서 수행할 계산 번호 0~8
reg       decode_save;  // 0: 곱셈 입력 준비 단계, 1: 결과 저장 단계


// DECODE의 내부 단계 진행. 상태를 나가면 언제나 첫 단계로 복귀한다.
// nonblocking(<=) 때문에 이 블록과 아래 곱셈 블록이 동일 클록에서
// decode_step/decode_save의 '클록 전' 값을 기준으로 동작한다.
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        decode_step <= DEC_DIMENSIONS;
        decode_save <= 1'b0;
    end else if (cstate != DECODE) begin
        decode_step <= DEC_DIMENSIONS;
        decode_save <= 1'b0;
    end else if (decode_step == DEC_DIMENSIONS) begin  // 첫 클록: Dimensions 계산을 마치고 첫 곱셈 단계로 이동
        decode_step <= DEC_FEATURE_AREA;
    end else if (!decode_save) begin  // 다음 클록: 준비 완료 표시만 올림 (곱셈 입력 FF가 같은 에지에 갱신)
        decode_save <= 1'b1;
    end else begin
        decode_save <= 1'b0;  // 결과 저장 완료 후 준비 단계로 돌아감
        if (decode_step != DEC_CONV_AREA)
            decode_step <= decode_step + 1'b1;
    end
end

// 명령의 크기·채널 정보를 실제 제어 레지스터에 반영.
// INPUT과 MAC은 cfg 필드 해석이 다르다. 이미 저장해 둔 ctrl_ow/ctrl_oc는 이전 계층의 출력 정보로 재활용되기도 한다.
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        ctrl_fw <= '0; ctrl_fc <= '0;
        ctrl_kw <= '0; ctrl_kc <= '0;
        ctrl_ow <= '0; ctrl_oc <= '0;
        stride_two <= 1'b0;
        padding_one <= 1'b0;
    end else if (cstate == DECODE && decode_step == DEC_DIMENSIONS) begin
        if (input_command) begin  // INPUT이면 새 Feature의 너비/채널을 기록
            ctrl_fw <= command_size;
            ctrl_fc <= command_channels;
            ctrl_ow <= command_size;
            ctrl_oc <= command_channels;
        end else begin
            if (!after_skip) begin  // Skip 직후가 아니면 이전 Output 크기를 다음 Input 크기로 승계
                ctrl_fw <= ctrl_ow;
                ctrl_fc <= ctrl_oc;
            end
            if (mac_enable) begin  // Convolution 명령이면 커널/출력 조건을 추가 갱신
                ctrl_kw <= command_size;
                ctrl_kc <= command_channels;
                ctrl_ow <= gap_enable ? '0 : CONFIG_DATA_BITWIDTH'(next_output_w_m1);  // GAP이면 최종 출력 공간 너비는 1 (=저장된 0)
                ctrl_oc <= command_channels;
                stride_two <= command[8];  // Stride flag: 0=1칸 이동, 1=2칸 이동
                padding_one <= command[9];  // Padding flag: 0=없음, 1=가장자리 1픽셀
            end
        end
    end
end




// [SECTION E] 연산에 필요한 전체 단어 수를 미리 계산
// Core가 수행하는 CNN MAC과 별개로, 여기의 DSP는 '몇 번 반복할까'를 계산.
// 두 피연산자 선택 -> 클록에서 각각 FF에 저장 -> 곱셈 -> 다음 클록에서 결과 저장.
// 여러 곱셈기를 동시에 놓지 않고 하나의 공유 곱셈기를 시간 분할해 사용한다.
// 각각의 결과는 아래 8개 레지스터에 저장되고 DMA 길이/주소 계산에 쓰인다.
//   feature_area     = FW * FW
//   feature_words    = feature_area * Cin
//   kernel_area      = KW * KW
//   taps_per_output  = kernel_area * Cin
//   kernel_words     = taps_per_output * Cout
//   output_area      = OW * OW
//   output_words     = output_area * OCh
//   conv_area        = conv_output_width ** 2


// 3. Word counts: one shared multiplier, with registered inputs ------------
reg [12:0] feature_area, kernel_area, output_area, conv_area;  // 최대 약 13비트 범위의 2차원 면적
reg [18:0] feature_words, output_words, taps_per_output;  // Feature/Output 총 원소 수와 출력 1개당 MAC tap 수
reg [24:0] kernel_words;  // Kernel 전체 원소 개수: 최대 25비트

reg [18:0] multiply_a, next_multiply_a;  // DSP 첫 번째 입력 피연산자를 저장하는 FF
reg [6:0]  multiply_b, next_multiply_b;  // DSP 두 번째 입력 피연산자를 저장하는 FF


// 조합 논리: decode_step에 따라 곱할 두 값을 선택한다.
// 기본값을 먼저 0으로 줘서 case 누락 시 래치(latch)가 생기지 않게 한다.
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

// 준비 단계에서는 피연산자 레지스터만 갱신한다.
// DSP로 이어지는 경로의 출발점이 이 FF가 되므로 입력 MUX/연산을 분리한다.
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

wire [25:0] multiply_result = multiply_a * multiply_b;  // 하나의 공유 곱셈기: 19bit × 7bit -> 최대 26bit 결과

// 결과 저장 단계: decode_save=1일 때만 해당 결과 FF에 기록.
// feature_words는 앞선 단계에서 이미 저장된 feature_area를 읽어 계산하는것을 고려함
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
            DEC_FEATURE_AREA:  feature_area    <= multiply_result[12:0];  // Feature 1채널의 픽셀 수
            DEC_FEATURE_WORDS: feature_words   <= multiply_result[18:0];  // 입력 Feature 전체 원소 수
            DEC_KERNEL_AREA:   kernel_area     <= multiply_result[12:0];  // 커널 1장의 픽셀 수
            DEC_TAPS:          taps_per_output <= multiply_result[18:0];  // 출력 1개를 계산할 때 필요한 입력/가중치 쌍 개수
            DEC_KERNEL_WORDS:  kernel_words    <= multiply_result[24:0];  // 전체 출력 채널의 가중치 원소 수
            DEC_OUTPUT_AREA:   output_area     <= multiply_result[12:0];  // 출력 1채널의 픽셀 수
            DEC_OUTPUT_WORDS:  output_words    <= mac_enable ?  // MAC이 아니면 Feature words를 그대로 사용; GAP은 채널당 1출력
                                         (gap_enable ? {12'd0, output_chans} : multiply_result[18:0]) :
                                         feature_words;
            DEC_CONV_AREA:     conv_area       <= multiply_result[12:0];  // GAP 관련 원래 Convolution 공간 면적
            default: ;
        endcase
    end
end

// Core에 넘기는 정적 반복 횟수/연산 flag
assign mac_iteration      = BITWIDTH_MAC_ITERATION'(taps_per_output);  // 출력 1원소의 MAC 반복 횟수
assign pooling_iteration  = BITWIDTH_POOLING_ITERATION'(1);  // 현 RTL은 Pooling iteration을 상수 1로 전달
assign gap_iteration      = BITWIDTH_GAP_ITERATION'(conv_area);  // GAP 연산에 사용하는 공간 면적
assign is_feature_in      = input_command && (cstate == IN_FEATURE);  // IN_FEATURE 동안 INPUT 명령이면 1
assign is_skip_connection = residual_enable;  // Residual 연산 활성화 플래그를 그대로 전달



// [SECTION F] DMA 수신 / 송신 Handshake 와 counter
// 전송 원칙: VALID=1 AND READY=1 인 상승 edge에서만 전송
// 입력 세 종류의 READY는 해당 상태일 때만 활성화한다.

// 4. DMA handshakes and progress ---------------------------------------------
assign dma_feature_ready = (cstate == IN_FEATURE);
assign dma_kernel_ready  = (cstate == IN_KERNEL);
assign dma_bias_ready    = (cstate == IN_BIAS);

wire take_feature = dma_feature_valid && dma_feature_ready;  // Feature 입력 1개를 실제로 받은 clock
wire take_kernel  = dma_kernel_valid  && dma_kernel_ready;  // Kernel 입력 1개를 실제로 받은 clock
wire take_bias    = dma_bias_valid    && dma_bias_ready;  // Bias 입력 1개를 실제로 받은 clock
wire take_result  = dma_result_valid  && dma_result_ready;  // 결과 출력 1개가 실제로 수신 측에 전달된 clock

reg [18:0] cnt_feature, cnt_output, cnt_dma_output;  // 입력 Feature, Core 결과, DMA 출력 진행 횟수
reg [24:0] cnt_kernel;  // Kernel 입력 원소 개수 counter
reg [6:0]  cnt_bias;  // Bias 입력 원소 개수 counter
reg issue_done;  // RUN에서 마지막 입력 발행을 완료했는지 기억
wire issue_core = (cstate == RUN) && !issue_done;  // 아직 마지막 입력을 발행하지 않은 RUN clock만 Core 입력 발행


// 메모리가 동기식 Read이므로 주소를 write해도 동시에 데이터가 나오지 않는다.
// OUTPUT의 첫 두 클록은 RAM/출력 파이프라인 채우기에 사용한다.
// cnt_dma_output=0,1에서는 VALID=0, 2부터 결과 VALID=1.
assign dma_result_valid = (cstate == OUTPUT) &&
                          (cnt_dma_output >= 19'd2) &&
                          (cnt_dma_output < output_words + 19'd2);  // 파이프라인 첫 2clock 제외, 예상 총 출력 개수 안에서만 유효
assign dma_result_last  = dma_result_valid &&
                          (cnt_dma_output == output_words + 19'd1);  // LAST 판단은 +2 오프셋이 반영된 마지막 bit 위치


// 각 진행 counter는 관련 State를 벗어나면 0으로 초기화된다.
// RUN의 cnt_output은 Core의 out_enable을 사용하여 실제 출력이 나올 때만 +1 증가한다.
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        cnt_feature    <= 0;
        cnt_kernel     <= 0;
        cnt_bias       <= 0;
        cnt_output     <= 0;
        cnt_dma_output <= 0;
    end else begin
        if (cstate != IN_FEATURE) cnt_feature <= 0;
        else if (take_feature)    cnt_feature <= cnt_feature + 1'b1;  // 정상 Feature handshake할 때 +1

        if (cstate != IN_KERNEL)  cnt_kernel <= 0;
        else if (take_kernel)     cnt_kernel <= cnt_kernel + 1'b1;  // 정상 Kernel handshake 할 때 +1

        if (cstate != IN_BIAS)    cnt_bias <= 0;
        else if (take_bias)       cnt_bias <= cnt_bias + 1'b1;  // 정상 Bias handshake 할 때 +1

        if (cstate != RUN)        cnt_output <= 0;
        else if (out_enable)      cnt_output <= cnt_output + 1'b1;  // Core가 실제 결과를 내보낸 클록마다 +1

        if (cstate != OUTPUT)     cnt_dma_output <= 0;
        else if (cnt_dma_output < 2 || take_result)  // 초기 2 clock 또는 실제 결과 Handshake일 때만 진행
                                   cnt_dma_output <= cnt_dma_output + 1'b1;
    end
end



// [SECTION G] RUN: Core 입력 데이터의 순회 순서
// 일반 MAC Convolution은 아래 6중 중첩 반복문을 하드웨어 카운터로 구현했음
// 각 끝 조건(end_*)은 해당 좌표가 마지막 값(size-1)에 왔는지 검사


// 5. Core read order and completion -------------------------------------------
reg [CONFIG_DATA_BITWIDTH-1:0] out_x, out_y, in_ch;  // 출력 x/y 좌표와 현재 입력 채널 (각 0~63)
reg [CONFIG_DATA_BITWIDTH-1:0] tap_x, tap_y, out_ch;  // Kernel x/y 위치와 현재 출력 채널

wire end_tap_x = (tap_x == ctrl_kw);  // 커널 가로 끝에 도달했는가
wire end_tap_y = (tap_y == ctrl_kw);  // 커널 세로 끝에 도달했는가
wire end_in_ch = (in_ch == ctrl_fc);  // 입력 채널 끝에 도달했는가
wire end_out_x = ({1'b0, out_x} == conv_width);  // 출력 가로 좌표가 마지막인가
wire end_out_y = ({1'b0, out_y} == conv_width);  // 출력 세로 좌표가 마지막인가

wire step_tap_y  = end_tap_x;  // tap_x를 한 번 순회하면 tap_y를 +1
wire step_in_ch  = step_tap_y && end_tap_y;  // kernel x/y가 모두 끝나야 입력 채널을 +1
wire step_out_x  = step_in_ch && end_in_ch;  // 입력 채널까지 끝나야 출력 x를 +1
wire step_out_y  = step_out_x && end_out_x;  // 출력 x도 끝나야 출력 y를 +1
wire step_out_ch = step_out_y && end_out_y;  // 출력 y까지 끝나야 출력 채널을 +1

wire last_mac_input  = step_out_ch && (out_ch == ctrl_oc);  // MAC의 최종 입력을 발행하는 순간
wire last_skip_input = (out_x == ctrl_fw) &&  // 비MAC 경로의 마지막 Feature 원소 여부
                       (out_y == ctrl_fw) && (in_ch == ctrl_fc);


// issue_done은 마지막 Core '입력'을 발행한 뒤 1이 된다.
// 마지막 입력을 발행한 다음에도 Core 파이프라인에서 늦게 나오는 출력이 남아 있을 수 있다. 
// 이를 위에 완료 판정에는 cnt_output을 함께 사용했음
always @(posedge clk or negedge nrst) begin
    if (!nrst) issue_done <= 1'b0;
    else if (cstate != RUN) issue_done <= 1'b0;
    else if (issue_core && (mac_enable ? last_mac_input : last_skip_input))
        issue_done <= 1'b1;
end

// RUN 좌표 counter 본체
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
        end else begin  // MAC를 거치지 않는 경로: Feature x/y/채널만 순차 순회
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




// [SECTION H] BRAM 주소용 '선형 커서(cursor)' 관리
// 다차원 좌표를 매 클록 복잡하게 곱해서 BRAM 주소를 만들지 않으려는 구조.
// feature_channel_base: 입력 채널이 바뀔 때 면적(feature_area)만큼 이동
// kernel_channel_base : 출력 채널 시작 Kernel 주소
// kernel_linear_addr  : 현재 순회할 Kernel 원소 주소
// residual_linear_addr: Residual/Shortcut 경로에 사용할 읽기 주소

// 6. Linear address cursors ----------------------------------------------------
// BRAM으로 바로 주소 를 내보내기 위해 각 채널 시작 주소를 저장함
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


// Output는 순차적으로 저장됨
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
        if (cstate == OUTPUT &&  // OUTPUT의 마지막 주소 또는 1원소 출력에서 0으로 되돌림
            (output_words == 19'd1 || cnt_dma_output == output_words))
            write_linear_addr <= 0;
        else
            write_linear_addr <= write_linear_addr + 1'b1;
    end
end




// [SECTION I] Feature 주소에서 y*width 곱셈을 제거한 '행 오프셋' 기법
// 보통 Feature 주소 = 채널 시작주소 + y*FeatureWidth + x 
// 여기서는 누적 row_offset 레지스터를 쓰고, 행이 바뀔 때만 +row_size를 실행한다

// output_row_offset: 현재 출력 위치에 해당하는 커널 창의 시작 행 위치
// read_row_offset  : 현재 tap_y까지 반영한 실제 읽을 행 위치
// signed(부호 포함)를 쓰는 이유: Padding=1이면 좌표/오프셋이 -1이 될 수 있음.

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
            if (step_in_ch) begin  // 현재 입력 채널의 Kernel tap 순회를 마친 경우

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




// [SECTION J] Padding/Stride를 반영한 실제 Feature 읽기 좌표
// source_x = out_x * stride + tap_x - padding
// source_y = out_y * stride + tap_y - padding
// padded_input=1인 경우 주소는 임의 0으로 보내고 is_zero=1로 Core에 알려 실제 유효 Feature를 대신해 0을 쓰도록 한다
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
wire [18:0] input_address = (mac_enable && padded_input) ? 19'd0 :  // 채널 오프셋 + 누적 행 오프셋 + x; Padding 밖이면 0번지
    feature_channel_base + {{3{read_row_offset[15]}}, read_row_offset} +
    {12'd0, read_x};

wire [18:0] output_read_address = write_linear_addr +  // OUTPUT에서 실제 전송이 일어나는 사이클의 BRAM 읽기 주소 조정
    ((cstate == OUTPUT && take_result) ? 19'd1 : 19'd0);


// BRAM Read는 동기식이므로 요청 주소와 Core 유효 입력 시점을 정렬해야 함
// in_enable과 is_zero는 상승 에지에 등록되어 다음 클록 구간에 적용된다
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




// [SECTION K] 메인 FSM 상태 전이 (Controller의 제어 중심)
// 위의 각 블록은 '상태에 따른 신호 계산'을 담당하고,여기서는 '언제 다음 상태로 갈지'를 결정함
// DMA에서는 LAST가 예상 마지막 원소에서만 1인지 검증
// RUN에서는 마지막 Core 입력 발행(issue_done)뿐 아니라 실제 출력 개수도 검사
// 실수로 LAST를 일찍 보내면 ERROR로 가며, 이 코드는 ERROR에서 자동 복구하지 않는다
// 7. FSM: all DMA lengths are precomputed; RUN only tests registers ----------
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
                else cstate <= RUN;  // 그 외 명령은 Core RUN 경로로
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

            ERROR: cstate <= ERROR;  // ERROR 유지. Reset 필요
            default: cstate <= ERROR;
        endcase
    end
end




// [SECTION L] BRAM 쓰기 Enable과 주소의 최종 연결
// 개념: 입력 저장에는 DMA 카운터 주소, RUN 출력 저장에는 write_linear_addr
// 두 Feature bank에 '동일한 주소'를 제공하고 Enable로 실제 쓰기 bank를 선택
// Kernel/Bias는 각각 입력 카운터와 RUN 읽기 주소를 사용한다.
// 이 블록에서는 BRAM 데이터를 직접 저장하지 않고 주소/Enable만 만든다
// data wire는 top_bottleneck에서 DMA/Core와 Buffer 사이를 연결한다
// 8. BRAM write enables and addresses -----------------------------------------
wire loading_feature = (cstate == IN_FEATURE) && take_feature;  // Feature 입력 스트림을 수신해 BRAM에 기록할 때
wire saving_feature  = (cstate == RUN) && !input_command && out_enable;  // Core 결과를 Feature BRAM에 저장할 때

assign fmem_wr_enable[0] = (!is_fmem0_in) && (loading_feature || saving_feature);  // Feature bank0의 Write Enable 선택
assign fmem_wr_enable[1] = ( is_fmem0_in) && (loading_feature || saving_feature);  // Feature bank1의 Write Enable 선택

// Both feature banks use the same address; the bank select is in write enable.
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
