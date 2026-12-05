// ResNet20 CMD 필드와 현재 FB/RB 형상으로 DMA 수신, 코어 발행, 결과 저장·송신을 제어한다.
// 데이터는 top_bottleneck에서 BRAM과 코어 사이를 흐른다. 아래 주소는 모두 16비트 워드 단위다.
// 진혁 R2 계열의 FSM과 외부 포트는 R7에서 이어받았다. R8에서는 내부 이름과 배치를 정리했다.
module controller #(
    parameter integer CONFIG_BITWIDTH               = 32,
    parameter integer BITWIDTH_MAC_ITERATION        = 16,
    parameter integer BITWIDTH_POOLING_ITERATION    = 16,
    parameter integer BITWIDTH_GAP_ITERATION        = 16,
    parameter integer LAYER_DEPTH                   = 30, // 기존 인스턴스 호환용. 디코드에는 쓰지 않는다.
    // 용량 파라미터는 워드 수가 아니라 주소 폭이다. 기본 FB·RB는 각각 2¹⁴워드, KB는 2¹⁶워드, BB는 64워드다.
    parameter integer BRAM_FEATRE_CAPACITY          = 14,
    parameter integer BRAM_KERNEL_CAPACITY          = 16,
    parameter integer BRAM_BIAS_CAPACITY            = 6,
    parameter integer CONFIG_DATA_BITWIDTH          = 6,
    parameter integer ADDR_BITWIDTH                 = 3
) (
    // clk는 AXI 클럭이다. nrst는 래퍼에서 동기화한 리셋으로, 아래 레지스터는 상승 에지에서 0인지 검사한다.
    input  wire                                  clk,
    input  wire                                  nrst,

    // CMD(0x6000_0000) 쓰기값이 cfg로 온다. 입력·가중치 워드는 이 레지스터에 쓰지 않는다.
    input  wire [CONFIG_BITWIDTH-1:0]            cfg,
    input  wire                                  cfg_enable,        // axi_lite_reg의 cfg_write. CMD 쓰기 다음 클럭에 한 번 올라간다.
    output wire [3:0]                            cfg_response_out,  // CMD 읽기의 [31:28]. [27:0]은 쓴 명령값이다.
    // 이 다섯 enable은 코어에서 적용할 연산을 고른다. 실제 입력 한 워드가 유효한지는 in_enable로 알린다.
    output wire                                  mac_enable,
    output wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,
    output wire                                  residual_enable,
    output wire                                  relu_enable,
    output wire                                  pooling_enable,
    output wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    output wire                                  gap_enable,
    output wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,
    // 마지막 로짓 수락을 알리는 내부 펄스다. AXI 래퍼 밖에는 연결되지 않아 PS는 CMD의 응답을 읽는다.
    output wire                                  end_of_file,

    output reg                                   in_enable,  // 코어에 ready는 없다. 이 신호가 1인 동안 제시한 입력을 다음 상승 에지에 받는다.
    output reg                                   feed_pad,  // top이 FB 값 대신 0을 선택한다.
    output reg                                   feed_skip,  // top이 FB 값 대신 RB의 단축 경로 값을 선택한다.
    // 코어가 낸 결과 한 워드가 유효하다는 표시다. DMA가 받아 갈 수 있는지는 별도 입력 dma_result_ready로 본다.
    input  wire                                  out_enable,

    // DMA 입력 세 묶음은 제어선만 받는다. feature의 16비트 TDATA는 top에서 FB의 쓰기 데이터로 간다.
    input  wire                                  dma_feature_valid,
    output wire                                  dma_feature_ready,
    input  wire                                  dma_feature_last,

    // 가중치는 KB에, 편향은 BB에 쓴다. 두 채널에는 각각 ready와 last가 있다.
    input  wire                                  dma_kernel_valid,
    output wire                                  dma_kernel_ready,
    input  wire                                  dma_kernel_last,

    input  wire                                  dma_bias_valid,
    output wire                                  dma_bias_ready,
    input  wire                                  dma_bias_last,

    // 출력 TVALID·TLAST를 만들고 수신 측 TREADY를 받는다. TDATA에는 top이 FB의 읽기값을 연결한다.
    output wire                                  dma_result_valid,
    input  wire                                  dma_result_ready,
    output wire                                  dma_result_last,

    // 두 FB의 쓰기 포트는 주소와 데이터를 공유하고 en·bank가 가리키는 한 뱅크만 쓴다.
    output wire                                  fmem_wr_en,
    output wire                                  fmem_wr_bank,      // 0은 FB0, 1은 FB1이다.
    output wire                                  fmem_wr_dma,       // 1이면 DMA 입력, 0이면 코어 결과를 쓴다.
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_wr_addr,
    // 두 FB에 같은 읽기 주소를 주고 top이 rd_bank로 어느 읽기값을 쓸지 고른다.
    output wire                                  fmem_rd_bank,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_rd_addr,
    // KB 쓰기 데이터는 dma_kernel_data, 읽기 데이터의 목적지는 코어의 kernel_data다.
    output wire                                  kmem_wr_en,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_wr_addr,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_rd_addr,
    // BB에는 출력 채널마다 편향 한 워드가 있다. 읽기값은 코어의 bias_data로 간다.
    output wire                                  bmem_wr_en,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_wr_addr,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_rd_addr,
    // RB에는 SKIP 경로의 코어 결과를 보관한다. 잔차 합산 때 top이 RB 읽기값을 in_data에 싣는다.
    output wire                                  rmem_wr_en,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_wr_addr,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_rd_addr
);

    // == 내부 선언 ==
    // 공통 폭과 명령 형식
    localparam         BITWIDTH_CNT        = 32;
    localparam integer BITWIDTH_SIZE       = CONFIG_DATA_BITWIDTH + 1;  // 기본 7비트라 실제 채널 수 64도 저장한다. CMD의 크기 칸에는 63을 싣는다.
    localparam integer BITWIDTH_FMEM_ADDR  = BRAM_FEATRE_CAPACITY;
    // KB 주소와 탭 카운터에 공통으로 들어가는 하위 비트만 사용한다.
    localparam integer KERNEL_OFFSET_WIDTH = (BRAM_KERNEL_CAPACITY < BITWIDTH_MAC_ITERATION)
                                         ? BRAM_KERNEL_CAPACITY : BITWIDTH_MAC_ITERATION;

    // 내부 상태는 one-hot이다. PS가 읽는 4비트 응답과는 인코딩이 다르다.
    typedef enum logic [7:0] {
        STATE_IDLE       = 8'b00000001,
        STATE_DECODE     = 8'b00000010,
        STATE_IN_FEATURE = 8'b00000100,
        STATE_IN_PARAM   = 8'b00001000,
        STATE_RUN        = 8'b00010000,
        STATE_DRAIN      = 8'b00100000,
        STATE_OUTPUT     = 8'b01000000,
        STATE_ERROR      = 8'b10000000
    } state_t;

    // 소프트웨어가 읽는 4비트 응답이다. 예: 내부 DRAIN은 8'h20이다. 그 값을 CMD 읽기에 그대로 내보내지 않는다.
    typedef enum logic [3:0] {
        RESP_IDLE         = 4'b0000,
        RESP_DONE         = 4'b0001,
        RESP_INPUT        = 4'b0010,
        RESP_RUN          = 4'b0100,
        RESP_OUTPUT       = 4'b0110,
        RESP_DECODE_ERROR = 4'b1000, // 0x8: 해석할 수 없거나 현재 형상·용량에 맞지 않는다.
        RESP_INPUT_ERROR  = 4'b1010,
        // C와 E는 정의만 있고 아래 응답 분기에서는 내보내지 않는다.
        RESP_RUN_ERROR    = 4'b1100,
        RESP_OUTPUT_ERROR = 4'b1110
    } response_t;

    // 연산 종류를 표시하는 내부 번호다. 예: 버스 명령 바이트 0xC0은 이곳의 MAC_SKIP_CONV(6)로 해석한다.
    typedef enum logic [3:0] {
        MAC_IDLE                   = 4'd0,
        MAC_INPUT                  = 4'd1,
        MAC_CONV                   = 4'd2,
        MAC_SKIP                   = 4'd3,
        MAC_CONV_RELU              = 4'd4,
        MAC_CONV_RESIDUAL_RELU     = 4'd5,
        MAC_SKIP_CONV              = 4'd6, // 1×1 투영 합성곱. 유효한 연산이며 결과는 RB에 쓴다.
        MAC_CONV_RESIDUAL_RELU_GAP = 4'd7,
        MAC_FC_OUT                 = 4'd8
    } network_t;

    // CMD 비트 배치 참고용 타입(실제 디코드는 아래 cfg_update 비트 선택). 예: 0x03C20A50의 크기 세 칸은 15,2,2라서 Cout=16, K=3×3이다. Cin은 이 비트에 없다.
    typedef struct packed {
        logic [3:0]  status_nibble;  // [31:28] CMD 읽기 응답 자리. 실행 설정으로 쓰지 않는다.
        logic [17:0] size;           // [27:22], [21:16], [15:10]은 각각 값−1. INPUT·SKIP은 C,H,W, MAC 명령은 Cout,K,K다.
        logic        padding;        // [9]     1이면 입력 경계 밖 한 칸을 0으로 채운다.
        logic        stride_shift;   // [8]     0이면 한 칸, 1이면 두 칸씩 창을 옮긴다.
        logic        is_skip;        // [7]     1이면 코어 결과의 목적지는 FB가 아니라 RB다.
        logic [4:0]  core_enable;    // [6:2]   상위부터 MAC, 잔차 덧셈, ReLU, 풀링, GAP.
        logic        output_enable;  // [1]     저장한 결과를 DMA로 보낼지 정한다.
        logic        input_enable;   // [0]     INPUT의 표시. 실제 디코더는 [7:0] 전체가 0x01인지 본다.
    } op_code_t;

    // 상태와 CMD 필드
    state_t    state_now;
    response_t resp_state;       // PS가 다음 명령 전에 읽을 수 있도록 보관하는 응답.
    network_t  layer_state;      // 마지막 DECODE 에지에 저장한 연산.
    network_t  decoded_command;  // 지금 명령 바이트에서 해석한 연산.

    // IDLE에서 수락한 CMD를 다음 명령까지 보관한다. SW가 보는 레지스터 값과 실행 중 설정은 다를 수 있다.
    reg [CONFIG_BITWIDTH-1:0] cfg_update;
    reg                       cfg_enable_past;
    wire                      cfg_transition;

    wire in_decode_state;
    wire in_feature_load_state;
    wire in_run_state;
    wire in_drain_state;
    wire in_output_state;

    wire       padding;
    wire       stride_shift;
    wire       is_skip;
    wire       output_enable;
    wire [5:0] field_c;
    wire [5:0] field_h;
    wire [5:0] field_w;

    // 입력 형상과 명령 유효성
    // 정사각형 주 경로와 RB에 실제로 저장을 끝낸 형상. 한 변은 log2로 보관한다.
    logic       main_valid;
    logic       rb_valid;
    logic [2:0] main_side_log;
    logic [2:0] rb_side_log;
    logic [6:0] main_channels;
    logic [6:0] rb_channels;

    wire [6:0] cmd_channels;
    wire [6:0] main_side;
    wire       is_input_command;
    wire       is_copy;
    wire       is_fc;
    wire       k1_no_pad;
    wire       k3_pad;
    wire       same_channels;
    wire       block_input;
    wire       down_channels;
    wire       rb_matches;
    logic      fields_ok;

    // 연산 준비와 워드 수
    logic [1:0] prep_phase;
    wire        prep_last;
    logic       syntax_shape_ok;
    logic [2:0] input_row_shift;
    logic [2:0] output_side_log;
    logic [2:0] pixel_to_word_shift;
    logic [2:0] cout_shift;  // 일반 MAC의 가중치 수는 taps << log2(Cout). FC 10은 별도 처리한다.

    logic [BITWIDTH_SIZE-1:0] size_kernel;
    logic [BITWIDTH_SIZE-1:0] input_channel;
    logic [BITWIDTH_SIZE-1:0] output_channel;
    logic [BITWIDTH_SIZE-1:0] input_width;
    wire [BITWIDTH_SIZE-1:0]  input_height;
    logic [BITWIDTH_SIZE-1:0] output_width;
    wire [BITWIDTH_SIZE-1:0]  output_height;

    logic [9:0]             taps;    // 9 x 64 = 576까지. 포트 폭으로 자르기 전에 검사한다.
    logic [10:0]            pixels;  // GAP 평균에 묶을 채널당 픽셀 수. 최대 32 x 32.
    logic [16:0]            feature_words;
    logic [16:0]            kernel_words;
    logic [16:0]            spatial_words;
    wire [16:0]             stored_words;
    wire                    capacity_ok;
    wire                    command_ok;
    wire [BITWIDTH_CNT-1:0] expected_result_words;

    // last_index는 마지막 워드의 주소다. 16개를 받는다면 개수 16이 아니라 주소 15와 TLAST를 대조한다.
    wire [BITWIDTH_CNT-1:0] feature_last_index;
    wire [BITWIDTH_CNT-1:0] kernel_last_index;
    wire [BITWIDTH_CNT-1:0] bias_last_index;
    wire [BITWIDTH_CNT-1:0] result_last_index;

    // DMA 수신·송신
    // 수신 전에는 다음 쓰기 주소, 수락 후에는 지금까지 받은 워드 수다. 셋은 각자 자기 스트림만 센다.
    reg [BITWIDTH_CNT-1:0] cnt_feature;
    reg [BITWIDTH_CNT-1:0] cnt_kernel;
    reg [BITWIDTH_CNT-1:0] cnt_bias;
    // KB·BB 수신 완료를 따로 기억한다. 두 채널의 TLAST가 같은 에지일 필요는 없다.
    reg                    kernel_done;
    reg                    bias_done;

    wire dma_feature_hk;
    wire dma_kernel_hk;
    wire dma_bias_hk;
    wire at_last_kernel_word;
    wire at_last_bias_word;
    wire kernel_tlast_error;
    wire bias_tlast_error;
    wire parameter_tlast_error;

    reg [BITWIDTH_CNT-1:0] cnt_result;  // DMA가 수락한 로짓 수. 다음에 읽을 FB 주소이기도 하다.
    // 동기 FB의 현재 읽기 주소에 해당하는 값이 나왔는지 기억한다. OUTPUT에 들어간 직후에는 아직 0이다.
    reg                    dma_result_loaded;
    wire                   dma_result_hk;

    // 단계별 완료 조건
    wire feature_end;         // 입력 feature의 마지막 워드 수락.
    wire run_end;             // 마지막 입력 슬롯 발행. 이때 결과 쓰기는 아직 남아 있다.
    wire drain_end;           // 코어 결과를 필요한 개수만큼 BRAM에 저장.
    wire dma_result_last_hk;  // DMA가 마지막 결과를 수락 (valid & ready & last).
    wire cmd_done;
    reg  output_end;

    // 코어 입력 슬롯 발행
    // 한 출력 채널의 모든 픽셀을 먼저 발행한다. 각 픽셀 안에서는 커널 열이 가장 빨리 바뀐다.
    reg [BITWIDTH_SIZE-1:0]          addr_cout;
    reg [BITWIDTH_SIZE-1:0]          addr_out_row;
    reg [BITWIDTH_SIZE-1:0]          addr_out_col;
    reg [BITWIDTH_SIZE-1:0]          addr_cin;
    reg [BITWIDTH_SIZE-1:0]          addr_krow;
    reg [BITWIDTH_SIZE-1:0]          addr_kcol;
    reg [BRAM_KERNEL_CAPACITY-1:0]   kmem_base_addr;
    reg                              issue_shortcut;
    reg                              all_slots_issued;
    reg [BITWIDTH_MAC_ITERATION-1:0] counter_iteration_mac;  // 현재 출력점 안의 탭 번호. ResNet 첫 합성곱에서는 0~26이다.
    reg [BITWIDTH_FMEM_ADDR-1:0]     issue_residual_addr;

    wire [BRAM_KERNEL_CAPACITY-1:0] kernel_tap_offset;
    wire [BRAM_KERNEL_CAPACITY-1:0] kernel_channel_step;
    wire                            copy_feature;
    wire [BITWIDTH_SIZE-1:0]        issue_input_channel_count;
    wire [BITWIDTH_SIZE-1:0]        issue_feature_channel;
    wire                            last_kernel_tap;
    wire                            last_issue_pixel_in_channel;
    wire                            last_output_point;
    wire                            needs_residual_slot;
    wire                            slot_ends_output;
    wire                            core_issue;

    // BRAM 읽기 주소 파이프라인
    // S1은 발행 에지에서 잡은 좌표다. 패딩 탭의 입력 좌표는 음수일 수 있다.
    reg signed [BITWIDTH_SIZE+2:0] addr_in_row_s1;
    reg signed [BITWIDTH_SIZE+2:0] addr_in_col_s1;
    reg [BITWIDTH_SIZE-1:0]        feature_channel_s1;
    reg [BRAM_KERNEL_CAPACITY-1:0] kmem_rd_addr_s1;
    reg [BRAM_BIAS_CAPACITY-1:0]   bmem_rd_addr_s1;
    reg [BITWIDTH_FMEM_ADDR-1:0]   rmem_rd_addr_s1;
    reg                            slot_valid_s1;
    reg                            residual_slot_s1;

    // S2의 픽셀 번호에는 아직 채널 수가 반영되지 않았다.
    reg [BITWIDTH_FMEM_ADDR-1:0]   feature_pixel_index_s2;
    reg                            feature_out_of_bounds_s2;
    reg [BITWIDTH_SIZE-1:0]        feature_channel_s2;
    reg [BRAM_KERNEL_CAPACITY-1:0] kmem_rd_addr_s2;
    reg [BRAM_BIAS_CAPACITY-1:0]   bmem_rd_addr_s2;
    reg [BITWIDTH_FMEM_ADDR-1:0]   rmem_rd_addr_s2;
    reg                            slot_valid_s2;
    reg                            residual_slot_s2;

    // S3에서 픽셀 시작 워드 주소와 채널 번호가 맞춰진다. 같은 슬롯의 KB·BB·RB 주소도 여기서 준비된다.
    reg [BITWIDTH_FMEM_ADDR-1:0]   feature_pixel_base_addr_s3;
    reg                            feature_out_of_bounds_s3;
    reg [BITWIDTH_SIZE-1:0]        feature_channel_s3;
    reg [BRAM_KERNEL_CAPACITY-1:0] kmem_rd_addr_s3;
    reg [BRAM_BIAS_CAPACITY-1:0]   bmem_rd_addr_s3;
    reg [BITWIDTH_FMEM_ADDR-1:0]   rmem_rd_addr_s3;
    reg                            slot_valid_s3;
    reg                            residual_slot_s3;

    wire                          feature_in_bounds_s3;
    wire [BITWIDTH_FMEM_ADDR-1:0] core_in_f_addr;

    // 결과 저장과 BRAM 포트
    // 발행과 쓰기는 같은 좌표 카운터를 쓸 수 없다. RUN에서도 앞서 발행한 점의 결과가 먼저 돌아온다.
    reg [BITWIDTH_SIZE-1:0]       addr_wr_cout;
    reg [BITWIDTH_SIZE-1:0]       addr_wr_row;
    reg [BITWIDTH_SIZE-1:0]       addr_wr_col;
    reg [BITWIDTH_FMEM_ADDR-1:0]  write_output_addr;
    wire                          core_result_write;
    wire                          last_write_pixel_in_channel;
    wire [BITWIDTH_FMEM_ADDR-1:0] core_out_addr;
    reg [BITWIDTH_CNT-1:0]        cnt_output;        // 코어에서 받아 BRAM에 쓴 워드 수.
    reg                           fmem_active_bank;  // 현재 주 경로의 입력이 있는 FB 번호. 결과를 방금 쓴 FB와는 다를 수 있다.

    // == 연속 할당 ==
    // 상태와 CMD 필드
    // 다음 신호는 one-hot의 해당 비트다. 전체 상태 단어와 비교하는 것이 아니다.
    assign in_decode_state       = state_now[1];
    assign in_feature_load_state = state_now[2];
    assign in_run_state          = state_now[4];
    assign in_drain_state        = state_now[5];
    assign in_output_state       = state_now[6];
    assign cfg_response_out      = resp_state;
    // 값이 아니라 쓰기 펄스의 0→1을 검출한다. 같은 명령값을 다시 써도 중간에 펄스가 낮아졌으면 구분한다.
    assign cfg_transition        = (~cfg_enable_past) & cfg_enable;

    assign field_c         = cfg_update[27:22];
    assign field_h         = cfg_update[21:16];
    assign field_w         = cfg_update[15:10];
    assign padding         = cfg_update[9];  // 1이면 창의 시작 좌표에서 1을 뺀다.
    assign stride_shift    = cfg_update[8];  // 좌표식에서 시프트 수로 쓴다. 1은 보폭 2다.
    assign is_skip         = cfg_update[7];  // 결과를 RB에 쓰는 명령(0x80, 0xC0). RB를 읽는 표시는 아니다.
    assign mac_enable      = cfg_update[6];  // 0x80은 MAC을 끄고 복사하고, 0xC0은 MAC을 켜고 투영한다.
    assign residual_enable = cfg_update[5];  // 0x70·0x74에서 MAC 탭 뒤에 RB 워드 하나를 더 받는다.
    assign relu_enable     = cfg_update[4];  // 0x50·0x70·0x74는 음수 출력을 0으로 자른다.
    assign pooling_enable  = cfg_update[3];  // ResNet20 명령은 풀링 비트를 허용하지 않는다.
    assign gap_enable      = cfg_update[2];  // 0x74에서는 한 채널의 공간 평균만 저장한다.
    assign output_enable   = cfg_update[1];  // 0x42는 결과를 저장한 뒤 OUTPUT을 거친다.

    // 입력 형상과 명령 유효성
    assign cmd_channels     = {1'b0, field_c} + 7'd1;
    assign main_side        = 7'd1 << main_side_log;
    assign is_input_command = decoded_command == MAC_INPUT;
    assign is_copy          = decoded_command == MAC_SKIP;
    assign is_fc            = decoded_command == MAC_FC_OUT;
    assign k1_no_pad        = field_h == 0 && field_w == 0 && !padding;
    assign k3_pad           = field_h == 2 && field_w == 2 && padding;
    assign same_channels    = cmd_channels == main_channels;
    assign block_input      = main_channels != 3 && main_side_log >= 3;
    assign down_channels    = (main_channels == 16 && cmd_channels == 32) ||
                              (main_channels == 32 && cmd_channels == 64);
    assign rb_matches       = rb_valid && rb_side_log == main_side_log && rb_channels == main_channels;

    // 연산 준비와 워드 수
    assign prep_last     = prep_phase == 2;
    assign input_height  = input_width;
    assign output_height = output_width;
    assign stored_words  = gap_enable ? 17'(output_channel) : spatial_words;
    assign capacity_ok   = BITWIDTH_SIZE >= 7 && feature_words <= (64'd1 << BRAM_FEATRE_CAPACITY) &&
                           stored_words <= (64'd1 << BRAM_FEATRE_CAPACITY) &&
                           (!mac_enable || (kernel_words <= (64'd1 << BRAM_KERNEL_CAPACITY) &&
                                            output_channel <= (64'd1 << BRAM_BIAS_CAPACITY) &&
                                            (taps >> BITWIDTH_MAC_ITERATION) == 0)) &&
                           (!gap_enable || (pixels >> BITWIDTH_GAP_ITERATION) == 0);
    assign command_ok    = syntax_shape_ok && capacity_ok;

    assign mac_iteration     = BITWIDTH_MAC_ITERATION'(taps);
    assign pooling_iteration = '0;
    // GAP는 채널마다 pixels개를 받아 한 워드만 쓴다. DRAIN은 축소된 stored_words를 센다.
    assign gap_iteration     = BITWIDTH_GAP_ITERATION'(pixels);

    assign expected_result_words = BITWIDTH_CNT'(stored_words);
    assign feature_last_index    = BITWIDTH_CNT'(feature_words) - 1'b1;
    assign kernel_last_index     = BITWIDTH_CNT'(kernel_words) - 1'b1;
    assign bias_last_index       = (output_channel != 0) ? BITWIDTH_CNT'(output_channel) - 1'b1 : '0;
    assign result_last_index     = expected_result_words - 1'b1;

    // DMA 수신·송신
    // IN_FEATURE에서만 FB0으로 받을 수 있다. valid 없이 ready만 올라간 클럭은 쓰지도 세지도 않는다.
    assign dma_feature_ready = (state_now == STATE_IN_FEATURE);
    // 예: KB가 먼저 끝나면 kernel_ready만 0이 된다. BB는 자기 마지막 워드까지 계속 받을 수 있다.
    assign dma_kernel_ready  = (state_now == STATE_IN_PARAM) && !kernel_done;
    assign dma_bias_ready    = (state_now == STATE_IN_PARAM) && !bias_done;
    // R2 이름의 hk는 핸드셰이크다. valid와 ready가 함께 선 에지에서만 해당 워드를 수락한다. TLAST만으로는 끝나지 않는다.
    assign dma_feature_hk    = dma_feature_valid & dma_feature_ready;
    assign dma_kernel_hk     = dma_kernel_valid && dma_kernel_ready;
    assign dma_bias_hk       = dma_bias_valid && dma_bias_ready;

    assign at_last_kernel_word   = (cnt_kernel == kernel_last_index);
    assign at_last_bias_word     = (cnt_bias == bias_last_index);
    // ResNet 첫 합성곱은 KB[431]·BB[15]에서만 각 TLAST=1이어야 한다. 이르거나 끝에서 빠지면 수락한 쪽에서 오류다.
    assign kernel_tlast_error    = dma_kernel_hk && (dma_kernel_last != at_last_kernel_word);
    assign bias_tlast_error      = dma_bias_hk && (dma_bias_last != at_last_bias_word);
    assign parameter_tlast_error = kernel_tlast_error || bias_tlast_error;

    assign dma_result_valid = in_output_state & dma_result_loaded;
    // ResNet은 10번째 로짓(cnt_result=9)에만 last가 붙는다. ready=0이면 valid와 last를 그대로 유지한다.
    assign dma_result_last  = dma_result_valid & (cnt_result == result_last_index);
    assign dma_result_hk    = dma_result_valid & dma_result_ready;

    // 단계별 완료 조건
    // ResNet INPUT은 FB0[3071]에 쓰는 에지에 TLAST도 1이어야 끝난다.
    assign feature_end        = in_feature_load_state & dma_feature_hk & dma_feature_last
                                & (cnt_feature == feature_last_index);
    assign run_end            = core_issue & last_output_point & slot_ends_output;
    // cnt_output은 마지막 주소가 아니라 쓴 개수다. 예: 10번째 쓰기 에지 직후 10, 그다음 에지에 DRAIN을 떠난다.
    assign drain_end          = in_drain_state & (cnt_output == expected_result_words);
    assign dma_result_last_hk = in_output_state & dma_result_hk & dma_result_last;
    // INPUT은 마지막 수신, 중간층은 저장 수 확인, FC는 마지막 송신 수락이 각자의 DONE 조건이다.
    assign cmd_done           = feature_end | (drain_end & ~output_enable) | dma_result_last_hk;
    assign end_of_file        = output_end;

    // 코어 입력 슬롯 발행
    assign kernel_tap_offset   = counter_iteration_mac[KERNEL_OFFSET_WIDTH-1:0];
    assign kernel_channel_step = mac_iteration[KERNEL_OFFSET_WIDTH-1:0];

    // 단순 SKIP은 채널을 합산하지 않는다. 각 출력점에서 같은 채널의 FB 워드 하나만 읽는다.
    assign copy_feature                = (layer_state == MAC_SKIP);
    assign issue_input_channel_count   = copy_feature ? BITWIDTH_SIZE'(1) : input_channel;
    assign issue_feature_channel       = copy_feature ? addr_cout : addr_cin;
    assign last_kernel_tap             = (addr_kcol == size_kernel - 1'b1)
                                         && (addr_krow == size_kernel - 1'b1)
                                         && (addr_cin == issue_input_channel_count - 1'b1);
    assign last_issue_pixel_in_channel = (addr_out_col == output_width - 1'b1)
                                         && (addr_out_row == output_height - 1'b1);
    assign last_output_point           = last_issue_pixel_in_channel && (addr_cout == output_channel - 1'b1);

    // 잔차를 더할 때만 마지막 곱셈 탭 뒤에 RB 읽기 슬롯이 하나 더 있다.
    assign needs_residual_slot = mac_enable & residual_enable;
    assign slot_ends_output    = needs_residual_slot ? issue_shortcut : last_kernel_tap;
    assign core_issue          = in_run_state & ~all_slots_issued;

    // BRAM 읽기 주소 파이프라인
    assign feature_in_bounds_s3 = !feature_out_of_bounds_s3;
    assign core_in_f_addr       = feature_pixel_base_addr_s3 + BITWIDTH_FMEM_ADDR'(feature_channel_s3);

    // 결과 저장과 BRAM 포트
    assign core_result_write           = out_enable & (in_run_state | in_drain_state);
    assign last_write_pixel_in_channel = (addr_wr_col == output_width - 1'b1)
                                         && (addr_wr_row == output_height - 1'b1);
    // GAP는 픽셀별 주소 대신 채널별 결과를 0번 워드부터 이어 쓴다.
    assign core_out_addr               = gap_enable ? BITWIDTH_FMEM_ADDR'(cnt_output) : write_output_addr;

    // 입력 DMA는 FB0에 쓴다. 코어의 일반 결과는 읽기 뱅크 반대편에, SKIP 결과는 RB에 쓴다.
    assign fmem_wr_en   = (in_feature_load_state & dma_feature_hk) | (core_result_write & ~is_skip);
    assign fmem_wr_bank = in_feature_load_state ? 1'b0 : ~fmem_active_bank;
    assign fmem_wr_dma  = in_feature_load_state;
    assign fmem_wr_addr = in_feature_load_state
                          ? BRAM_FEATRE_CAPACITY'(cnt_feature)
                          : BRAM_FEATRE_CAPACITY'(core_out_addr);
    // OUTPUT은 결과가 저장된 반대 뱅크를 순차 읽는다. 패딩 탭의 FB 주소는 0이고 코어 입력은 feed_pad가 0으로 고른다.
    assign fmem_rd_bank = in_output_state ? ~fmem_active_bank : fmem_active_bank;
    assign fmem_rd_addr = in_output_state
                          ? BRAM_FEATRE_CAPACITY'(cnt_result)
                          : (feature_in_bounds_s3 ? BRAM_FEATRE_CAPACITY'(core_in_f_addr) : '0);

    assign kmem_wr_en   = dma_kernel_valid & dma_kernel_ready;
    assign kmem_wr_addr = BRAM_KERNEL_CAPACITY'(cnt_kernel);
    assign kmem_rd_addr = kmem_rd_addr_s3;

    assign bmem_wr_en   = dma_bias_valid & dma_bias_ready;
    assign bmem_wr_addr = BRAM_BIAS_CAPACITY'(cnt_bias);
    assign bmem_rd_addr = bmem_rd_addr_s3;

    assign rmem_wr_en   = core_result_write & is_skip;
    assign rmem_wr_addr = BRAM_FEATRE_CAPACITY'(core_out_addr);
    assign rmem_rd_addr = BRAM_FEATRE_CAPACITY'(rmem_rd_addr_s3);

    // == 절차 로직 ==
    // 전체 네트워크의 순서가 아니라 이 연산의 피연산자와 결과 계약을 검사한다.
    // INPUT으로 시작/재시작. 복사·투영은 RB를 대체하며 잔차 합산은 유효한 RB를 한 번 소비한다.
    // [31:28]은 원래대로 명령 필드가 아니다. 아래에 없는 opcode 및 풀링 조합은 거부한다.
    always_comb begin
        case (decoded_command)
            MAC_INPUT: fields_ok = field_c == 2 && field_h == 31 && field_w == 31 && !padding && !stride_shift;
            MAC_SKIP: fields_ok = main_valid && block_input && same_channels && !padding && !stride_shift &&
                                  field_h == 6'(main_side - 1'b1) && field_w == field_h;
            MAC_SKIP_CONV: fields_ok = main_valid && block_input && k1_no_pad && stride_shift && down_channels;
            MAC_CONV_RELU: fields_ok = main_valid && k3_pad
                                                  && (stride_shift ? (block_input && down_channels) :
                                                                     ((main_channels == 3 && cmd_channels == 16) || (block_input && same_channels)));
            MAC_CONV_RESIDUAL_RELU, MAC_CONV_RESIDUAL_RELU_GAP:
                fields_ok = main_valid && block_input && k3_pad && !stride_shift && same_channels && rb_matches &&
                            (!gap_enable || (main_side_log == 3 && main_channels == 64));
            MAC_FC_OUT: fields_ok = main_valid && main_side_log == 0 && main_channels == 64 &&
                                    cmd_channels == 10 && k1_no_pad && !stride_shift;
            default: fields_ok = 1'b0;
        endcase
    end

    // C0: IDLE이 CMD를 잡는다. DECODE C1: 필드·형상, C2: 길이, C3: 용량 검사 후 DMA/RUN 또는 오류.
    // 준비 중 ready=0. RUN의 탭 발행 경로에는 아래의 워드 수 계산이 들어가지 않는다.
    always_ff @(posedge clk) begin
        if (!nrst || !in_decode_state) prep_phase <= 0;
        else prep_phase <= prep_phase + 1'b1;
        if (!nrst) begin
            syntax_shape_ok <= 1'b0;
            taps            <= '0;
            pixels          <= 1;
        end
        else if (in_decode_state && prep_phase == 0) begin
            syntax_shape_ok <= fields_ok;
            input_row_shift <= is_input_command ? 3'd5 : main_side_log;
            output_side_log <= is_input_command ? 3'd5 : main_side_log - 3'(stride_shift);
            input_channel   <= is_input_command ? BITWIDTH_SIZE'(3) : BITWIDTH_SIZE'(main_channels);
            output_channel  <= is_input_command ? '0 : BITWIDTH_SIZE'(cmd_channels);
            if (is_input_command) begin
                size_kernel <= '0;
                taps        <= '0;
            end
            else if (is_copy) begin
                size_kernel <= 1;
                taps        <= 1;
            end
            else begin
                size_kernel <= BITWIDTH_SIZE'({1'b0,field_w}) + 1'b1;
                // K=3에는 (Cin<<3)+Cin, K=1에는 Cin개의 탭을 발행한다.
                taps <= k3_pad ? ((10'(main_channels) << 3) + 10'(main_channels)) : 10'(main_channels);
            end
            if      (main_channels == 3) pixel_to_word_shift <= 1; // RGB: (픽셀<<1)+픽셀
            else if (main_channels[6])   pixel_to_word_shift <= 6;
            else if (main_channels[5])   pixel_to_word_shift <= 5;
            else                         pixel_to_word_shift <= 4;
            if      (field_c[5]) cout_shift <= 6; // Cout-1은 63, 31, 15 중 하나
            else if (field_c[4]) cout_shift <= 5;
            else                 cout_shift <= 4;
        end
        else if (in_decode_state && prep_phase == 1) begin
            input_width   <= BITWIDTH_SIZE'(1)  << input_row_shift;
            output_width  <= BITWIDTH_SIZE'(1)  << output_side_log;
            pixels        <= 11'd1              << {output_side_log, 1'b0};
            feature_words <= 17'(input_channel) << {input_row_shift, 1'b0};
            spatial_words <= 17'(output_channel) << {output_side_log, 1'b0};
            kernel_words  <= is_fc ?    ((17'(taps) << 3) + (17'(taps) << 1))   :   (17'(taps) << cout_shift);
        end
    end

    // INPUT은 FB0을 덮어쓰므로 수락한 순간 옛 형상을 폐기하고, 정확한 TLAST에서만 새 형상을 공개한다.
    always_ff @(posedge clk) begin
        if (!nrst) begin
            main_valid    <= 0;
            rb_valid      <= 0;
            main_side_log <= 0;
            main_channels <= 0;
            rb_side_log   <= 0;
            rb_channels   <= 0;
        end
        else if ((in_decode_state && prep_last && command_ok && is_input_command) || dma_result_last_hk) begin
            main_valid <= 0;
            rb_valid   <= 0;
        end
        else if (feature_end) begin
            main_valid    <= 1;
            main_side_log <= input_row_shift;
            main_channels <= 7'(input_channel);
        end
        else if (drain_end && !output_enable) begin
            if (is_skip) begin
                rb_valid    <= 1;
                rb_side_log <= output_side_log;
                rb_channels <= 7'(output_channel);
            end
            else begin
                main_side_log <= gap_enable ? 3'd0 : output_side_log;
                main_channels <= 7'(output_channel);
                if (residual_enable) rb_valid <= 0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!nrst) begin
            cfg_enable_past <= 1'b0;
        end
        else begin
            cfg_enable_past <= cfg_enable;
        end
    end

    always_ff @(posedge clk) begin
        if (!nrst) output_end <= 1'b0;
        else output_end <= dma_result_last_hk;
    end

    always_comb begin
        case (cfg_update[7:0])        // 아래 값은 명령 바이트다. FSM 상태 번호나 응답 니블과 다르다.
            8'h00: decoded_command = MAC_IDLE;
            8'h01: decoded_command = MAC_INPUT;
            8'h42: decoded_command = MAC_FC_OUT;
            8'h50: decoded_command = MAC_CONV_RELU;
            8'h70: decoded_command = MAC_CONV_RESIDUAL_RELU;
            8'h74: decoded_command = MAC_CONV_RESIDUAL_RELU_GAP;
            8'h80: decoded_command = MAC_SKIP;
            8'hC0: decoded_command = MAC_SKIP_CONV;
            // 모르는 조합은 MAC_IDLE로 돌린다. 유효한 연산 비트 몇 개가 맞아도 DECODE를 통과하지 못한다.
            default: decoded_command = MAC_IDLE;
        endcase
    end

    // [OUTPUT 마지막 워드 예] 아래 값은 에지 직전 값. 수신 측이 두 클럭 동안 READY를 내린 예다.
    // 에지                      O0     O1     O2
    // dma_result_valid / last   1/1    1/1    1/1      같은 마지막 워드를 계속 보여 준다.
    // dma_result_ready          0      0      1
    // dma_result_last_hk        0      0      1        마지막 수락은 O2 단 한 번이다.
    // state_now (post)          OUTPUT OUTPUT IDLE     O2 직후 resp_state=DONE, output_end=1.
    always_ff @(posedge clk) begin
        if (!nrst) begin
            cnt_result        <= '0;
            dma_result_loaded <= 1'b0;
        end
        else begin
            if (~in_output_state) begin
                cnt_result        <= '0;
                dma_result_loaded <= 1'b0;
            end
            // 수락 에지에서만 다음 주소로 넘긴다. 데이터 유효 표시를 내려 다음 FB 데이터가 나오기 전 한 클럭은 valid=0이다.
            else if (dma_result_hk) begin
                cnt_result        <= cnt_result + 1'b1;
                dma_result_loaded <= 1'b0;
            end
            else begin
                // 첫 읽기 에지 직후 FB 값과 데이터 유효 표시가 함께 유효하다. 다음 에지에 ready면 전송, 아니면 주소·데이터를 유지한다.
                dma_result_loaded <= 1'b1;
            end
        end
    end

    // [KB·BB 수신 예] KB가 먼저 끝난 경우. hk는 valid & ready인 상승 에지에서만 수락이다.
    //                                K0               B0               B1              B2
    // 수락한 마지막 워드 (pre)        KB 마지막         BB 마지막         없음            없음
    // kernel_done / bias_done (post)  1 / 0            1 / 1            1 / 1           1 / 1
    // state_now (post)                IN_PARAM         IN_PARAM         RUN             RUN
    // resp_state (post)               INPUT(2)         INPUT(2)         RUN(4)          IDLE(0)
    // B0에서 두 done이 모두 보이기 시작한다. FSM이 그 값을 읽어 RUN으로 가는 에지는 B1이다.
    always_ff @(posedge clk) begin
        if (!nrst) begin
            cnt_feature <= '0;
            cnt_kernel  <= '0;
            cnt_bias    <= '0;
            kernel_done <= 1'b0;
            bias_done   <= 1'b0;
        end
        else if (state_now == STATE_DECODE) begin
            // 새 층에는 앞 층의 수신 주소와 완료 표시를 물려주지 않는다.
            cnt_feature <= '0;
            cnt_kernel  <= '0;
            cnt_bias    <= '0;
            kernel_done <= 1'b0;
            bias_done   <= 1'b0;
        end
        else begin
            if (dma_feature_hk) begin
                cnt_feature <= cnt_feature + 1'b1;
            end
            // 두 if는 독립이다. 같은 에지에 KB와 BB가 모두 수락되면 두 주소가 모두 1씩 증가한다.
            if (dma_kernel_hk) begin
                cnt_kernel  <= cnt_kernel + 1'b1;
                kernel_done <= dma_kernel_last && at_last_kernel_word;
            end
            if (dma_bias_hk) begin
                cnt_bias <= cnt_bias + 1'b1;
                // 두 마지막 워드를 에지 E에서 함께 받으면 E 직후 둘 다 done=1, FSM은 E+1에서 RUN으로 넘어간다.
                bias_done <= dma_bias_last && at_last_bias_word;
            end
        end
    end

    // [하나의 패딩 탭을 따라가기] E0에 행=-1인 첫 탭을 낸 예. 연속 발행 시에도 아래는 같은 탭이다.
    // 에지                 E0             E1                  E2                 E3                E4
    // 주소/데이터 (post)    S1: 좌표       S2: 픽셀·범위 검사   S3: 읽기 주소 0    FB[0] 읽기값      다음 탭 진행
    // 유효 표시 (post)      slot_valid_s1  slot_valid_s2       slot_valid_s3      in_enable=1
    // 데이터 선택 (post)                                                       feed_pad=1 -> 숫자 0
    // 코어 입력 (pre)                                                                            이 탭의 0을 샘플
    // top_bottleneck이 데이터를 고른다. FB[0]을 읽었다는 것과 코어에 FB[0]을 넣었다는 것은 다르다.
    always_ff @(posedge clk) begin
        addr_in_row_s1     <= (addr_out_row << stride_shift) + addr_krow - padding;
        addr_in_col_s1     <= (addr_out_col << stride_shift) + addr_kcol - padding;
        feature_channel_s1 <= issue_feature_channel;
        kmem_rd_addr_s1    <= kmem_base_addr + kernel_tap_offset;
        bmem_rd_addr_s1    <= addr_cout;
        rmem_rd_addr_s1    <= issue_residual_addr;

        // 폭 32인 입력의 (행, 열)=(1, 2)는 픽셀 34다. 패딩 여부는 주소 폭으로 자르기 전의 좌표로 판정한다.
        feature_pixel_index_s2 <= (BITWIDTH_FMEM_ADDR'(addr_in_row_s1) << input_row_shift)
                                | BITWIDTH_FMEM_ADDR'(addr_in_col_s1);
        feature_out_of_bounds_s2 <= addr_in_row_s1 < 0 || addr_in_col_s1 < 0
                                 || addr_in_row_s1 >= $signed({3'b0, input_height})
                                 || addr_in_col_s1 >= $signed({3'b0, input_width});
        feature_channel_s2 <= feature_channel_s1;
        kmem_rd_addr_s2    <= kmem_rd_addr_s1;
        bmem_rd_addr_s2    <= bmem_rd_addr_s1;
        rmem_rd_addr_s2    <= rmem_rd_addr_s1;

        // RGB는 시프트로 2배 한 뒤 원래 픽셀 번호를 더한다. 픽셀 34의 시작은 102, 채널 2는 FB[104]다.
        feature_pixel_base_addr_s3 <= (feature_pixel_index_s2 << pixel_to_word_shift)
                                    + (input_channel == 3 ? feature_pixel_index_s2: '0);
        feature_out_of_bounds_s3 <= feature_out_of_bounds_s2;
        feature_channel_s3       <= feature_channel_s2;
        kmem_rd_addr_s3          <= kmem_rd_addr_s2;
        bmem_rd_addr_s3          <= bmem_rd_addr_s2;
        rmem_rd_addr_s3          <= rmem_rd_addr_s2;
    end

    always_ff @(posedge clk) begin
        if (!nrst) begin
            slot_valid_s1       <= 1'b0;
            slot_valid_s2       <= 1'b0;
            slot_valid_s3       <= 1'b0;
            residual_slot_s1    <= 1'b0;
            residual_slot_s2    <= 1'b0;
            residual_slot_s3    <= 1'b0;
            issue_residual_addr <= '0;
        end
        else begin
            // 주소 레지스터는 리셋하지 않는다. 빈 슬롯도 한 단계씩 밀어야 DRAIN에서 앞서 발행한 슬롯만 전달된다.
            slot_valid_s1    <= core_issue;
            slot_valid_s2    <= slot_valid_s1;
            slot_valid_s3    <= slot_valid_s2;
            residual_slot_s1 <= issue_shortcut;
            residual_slot_s2 <= residual_slot_s1;
            residual_slot_s3 <= residual_slot_s2;

            if (!in_run_state) begin
                issue_residual_addr <= '0;
            end
            else if (core_issue && slot_ends_output) begin
                // RB는 채널이 연속인 배열이다. 같은 채널의 다음 픽셀은 Cout 뒤, 다음 채널의 첫 픽셀은 주소 oc+1이다.
                issue_residual_addr <= last_issue_pixel_in_channel
                                     ? BITWIDTH_FMEM_ADDR'(addr_cout) + 1'b1
                                     : issue_residual_addr + BITWIDTH_FMEM_ADDR'(output_channel);
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!nrst) begin
            addr_cout             <= '0;
            addr_out_row          <= '0;
            addr_out_col          <= '0;
            addr_cin              <= '0;
            addr_krow             <= '0;
            addr_kcol             <= '0;
            counter_iteration_mac <= {BITWIDTH_MAC_ITERATION{1'b0}};
            kmem_base_addr        <= '0;
            issue_shortcut        <= 1'b0;
            all_slots_issued      <= 1'b0;
            in_enable             <= 1'b0;
            feed_pad              <= 1'b0;
            feed_skip             <= 1'b0;
        end
        else begin
            // BRAM이 S3 주소를 읽는 에지에 표시도 등록한다. 코어는 그다음 상승 에지에 데이터와 표시를 함께 받는다.
            in_enable <= slot_valid_s3;
            feed_pad  <= slot_valid_s3 & ~residual_slot_s3 & feature_out_of_bounds_s3;
            feed_skip <= slot_valid_s3 & residual_slot_s3;

            if (~in_run_state) begin
                addr_cout             <= '0;
                addr_out_row          <= '0;
                addr_out_col          <= '0;
                addr_cin              <= '0;
                addr_krow             <= '0;
                addr_kcol             <= '0;
                counter_iteration_mac <= {BITWIDTH_MAC_ITERATION{1'b0}};
                kmem_base_addr        <= '0;
                issue_shortcut        <= 1'b0;
                all_slots_issued      <= 1'b0;
            end
            else if (core_issue) begin
                if (~slot_ends_output) begin
                    if (last_kernel_tap) begin
                        // 다음 슬롯에서 같은 출력점의 RB 값을 읽을 때까지 좌표를 유지한다.
                        issue_shortcut <= 1'b1;
                    end
                    else begin
                        counter_iteration_mac <= counter_iteration_mac + 1'b1;
                        if (addr_kcol != size_kernel - 1'b1) begin
                            addr_kcol <= addr_kcol + 1'b1;
                        end
                        else begin
                            addr_kcol <= '0;
                            if (addr_krow != size_kernel - 1'b1) begin
                                addr_krow <= addr_krow + 1'b1;
                            end
                            else begin
                                addr_krow <= '0;
                                addr_cin  <= addr_cin + 1'b1;
                            end
                        end
                    end
                end
                else begin
                    addr_cin              <= '0;
                    addr_krow             <= '0;
                    addr_kcol             <= '0;
                    counter_iteration_mac <= {BITWIDTH_MAC_ITERATION{1'b0}};
                    issue_shortcut        <= 1'b0;

                    if (last_output_point) begin
                        all_slots_issued <= 1'b1;
                    end
                    else if (addr_out_col != output_width - 1'b1) begin
                        addr_out_col <= addr_out_col + 1'b1;
                    end
                    else begin
                        addr_out_col <= '0;
                        if (addr_out_row != output_height - 1'b1) begin
                            addr_out_row <= addr_out_row + 1'b1;
                        end
                        else begin
                            addr_out_row   <= '0;
                            addr_cout      <= addr_cout + 1'b1;
                            kmem_base_addr <= kmem_base_addr + kernel_channel_step;
                        end
                    end
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!nrst) begin
            addr_wr_cout      <= '0;
            addr_wr_row       <= '0;
            addr_wr_col       <= '0;
            write_output_addr <= '0;
            cnt_output        <= {BITWIDTH_CNT{1'b0}};
        end
        else if (in_decode_state) begin
            addr_wr_cout      <= '0;
            addr_wr_row       <= '0;
            addr_wr_col       <= '0;
            write_output_addr <= '0;
            cnt_output        <= {BITWIDTH_CNT{1'b0}};
        end
        else if (core_result_write) begin
            cnt_output <= cnt_output + 1'b1;
            write_output_addr <= last_write_pixel_in_channel
                               ? BITWIDTH_FMEM_ADDR'(addr_wr_cout) + 1'b1
                               : write_output_addr + BITWIDTH_FMEM_ADDR'(output_channel);
            if (addr_wr_col != output_width - 1'b1) begin
                addr_wr_col <= addr_wr_col + 1'b1;
            end
            else begin
                addr_wr_col <= '0;
                if (addr_wr_row != output_height - 1'b1) begin
                    addr_wr_row <= addr_wr_row + 1'b1;
                end
                else begin
                    addr_wr_row  <= '0;
                    addr_wr_cout <= addr_wr_cout + 1'b1;
                end
            end
        end
    end

    // [두 상태를 겹쳐 읽지 않기] state_now는 하드웨어 상태, resp_state는 PS가 읽는 별도 레지스터다.
    // 잘못된 CMD:  직전 상태     DECODE        ERROR         IDLE
    //               에지 후 상태  ERROR         IDLE          IDLE (새 CMD 없음)
    //               에지 후 응답  오류 8        IDLE(0)       IDLE(0)
    // 정상 DONE은 IDLE에서 새 쓰기가 없으면 유지된다. 오류 8/A는 ERROR 다음 에지에 0이 된다.
    // PS 응답 레지스터. case에 없는 RUN·ERROR에서는 아래 default가 RESP_IDLE을 기록한다.
    always_ff @(posedge clk) begin
        if (!nrst) begin
            resp_state <= RESP_IDLE;
        end
        else begin
            case (state_now)
                STATE_IDLE: begin
                    // 새 명령이 없으면 응답을 그대로 유지한다. DONE을 읽는 것만으로 지워지지 않는다.
                    if (cfg_transition & cfg_enable) begin
                        resp_state <= RESP_IDLE;
                    end
                end

                STATE_DECODE: if (prep_last) begin
                    if (command_ok)
                        resp_state <= is_copy ? RESP_RUN : RESP_INPUT;
                    else
                        resp_state <= RESP_DECODE_ERROR;
                end

                STATE_IN_FEATURE: begin
                    // 마지막 주소에서만 TLAST를 받아야 한다. 수락하지 않은 워드는 상태를 바꾸지 않는다.
                    if (dma_feature_hk) begin
                        if (dma_feature_last) begin
                            if (cnt_feature == feature_last_index) begin
                                resp_state <= RESP_DONE;
                            end
                            else begin
                                resp_state <= RESP_INPUT_ERROR;
                            end
                        end
                        else if (cnt_feature == feature_last_index) begin
                            resp_state <= RESP_INPUT_ERROR;
                        end
                    end
                end

                STATE_IN_PARAM: begin
                    if (parameter_tlast_error) begin
                        resp_state <= RESP_INPUT_ERROR;
                    end
                    else if (kernel_done & bias_done) begin
                        resp_state <= RESP_RUN;
                    end
                end

                STATE_DRAIN: begin
                    if (drain_end) begin
                        // FC는 저장 후에도 송신이 남는다. 그 외 층은 저장이 끝나면 DONE이다.
                        resp_state <= output_enable ? RESP_OUTPUT: RESP_DONE;
                    end
                end

                STATE_OUTPUT: begin
                    if (dma_result_last_hk) begin
                        resp_state <= RESP_DONE;
                    end
                end

                default: begin
                    resp_state <= RESP_IDLE;
                end
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (!nrst) begin
            state_now        <= STATE_IDLE;
            layer_state      <= MAC_IDLE;
            cfg_update       <= '0;
            fmem_active_bank <= 1'b0;
        end
        else begin
            case (state_now)
                STATE_IDLE: begin
                    // 바쁜 동안의 CMD 쓰기를 저장할 대기열은 없다. IDLE에서 본 cfg_enable 상승 에지에만 cfg를 잡는다.
                    if (cfg_transition & cfg_enable) begin
                        state_now  <= STATE_DECODE;
                        cfg_update <= cfg;
                    end
                    else begin
                        state_now <= STATE_IDLE;
                    end
                end

                STATE_DECODE: if (prep_last) begin
                    layer_state <= decoded_command;
                    if (command_ok) begin
                        if (is_input_command) begin
                            fmem_active_bank <= 1'b0;
                            state_now        <= STATE_IN_FEATURE;
                        end
                        else state_now <= is_copy ? STATE_RUN : STATE_IN_PARAM;
                    end
                    else state_now <= STATE_ERROR;
                end

                STATE_IN_FEATURE: begin
                    // 수락한 워드만 검사한다. 마지막 주소의 TLAST에서 FB0 쓰기와 DONE을 함께 마친다.
                    if (dma_feature_valid & dma_feature_ready) begin
                        if (dma_feature_last) begin
                            if (cnt_feature == feature_last_index) begin
                                state_now <= STATE_IDLE;
                            end
                            else begin
                                state_now <= STATE_ERROR;
                            end
                        end
                        else begin
                            // 마지막 주소에 TLAST가 없으면 다음 워드를 기다리지 않고 ERROR다. 그 전에 valid가 끊기면 수신 상태에 머문다.
                            if (cnt_feature == feature_last_index) begin
                                state_now <= STATE_ERROR;
                            end
                            else begin
                                state_now <= STATE_IN_FEATURE;
                            end
                        end
                    end
                    else begin
                        state_now <= STATE_IN_FEATURE;
                    end
                end

                STATE_IN_PARAM: begin
                    // 한 채널이라도 이번 수락의 TLAST 위치가 틀리면 오류가 우선이다. 정상일 때는 양쪽에 저장된 done을 기다린다.
                    if (parameter_tlast_error) begin
                        state_now <= STATE_ERROR;
                    end
                    else if (kernel_done & bias_done) begin
                        state_now <= STATE_RUN;
                    end
                    else begin
                        state_now <= STATE_IN_PARAM;
                    end
                end

                STATE_RUN: begin
                    // 마지막 입력 슬롯을 발행하면 DRAIN으로 간다. 첫 out_enable은 앞선 점의 결과일 수 있어 종료 조건으로 쓰지 않는다.
                    if (run_end) begin
                        state_now <= STATE_DRAIN;
                    end
                    else begin
                        state_now <= STATE_RUN;
                    end
                end

                STATE_DRAIN: begin
                    // 마지막 BRAM 쓰기 다음 에지에서 저장한 개수를 확인한다.
                    if (drain_end) begin
                        // FC_OUT은 로짓을 다 썼어도 아직 전송하지 않았다. 뱅크를 그대로 두고 OUTPUT에서 방금 쓴 FB를 읽는다.
                        if (output_enable) begin
                            state_now <= STATE_OUTPUT;
                        end
                        else begin
                            state_now <= STATE_IDLE;
                            // 주 경로 결과만 교대한다. SKIP과 투영 뒤에는 같은 FB를 다시 읽는다.
                            if (~is_skip) begin
                                fmem_active_bank <= ~fmem_active_bank;
                            end
                        end
                    end
                    else begin
                        state_now <= STATE_DRAIN;
                    end
                end

                STATE_OUTPUT: begin
                    // ResNet은 cnt_result=9여도 ready=0이면 그대로 대기한다. 10번째 로짓이 수락되는 에지에 IDLE과 DONE으로 간다.
                    if (dma_result_last_hk) begin
                        state_now <= STATE_IDLE;
                    end
                    else begin
                        state_now <= STATE_OUTPUT;
                    end
                end

                STATE_ERROR: begin
                    state_now <= STATE_IDLE;  // 내부 ERROR를 한 클럭만 거친다. 같은 에지에 응답 블록의 default가 응답을 IDLE로 되돌린다.
                end
                default: begin
                    state_now <= STATE_IDLE;
                end
            endcase
        end
    end

endmodule
