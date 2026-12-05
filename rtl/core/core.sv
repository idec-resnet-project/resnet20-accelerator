// 한 출력점의 유효 탭을 MAC에서 모은 뒤 잔차 덧셈 → ReLU → 최대 풀링 → GAP 순으로 넘긴다.
module core #(
    parameter integer BITWIDTH                   = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1
)(
    input  wire                                      clk,
    input  wire                                      nrst,

    input  wire                                      mac_enable,
    // 합성곱에서 출력 한 점의 탭 수는 입력 채널 수 × 커널 높이 × 커널 너비다. 첫 층은 3×3×3=27탭이다.
    input  wire [BITWIDTH_MAC_ITERATION-1:0]         mac_iteration,
    input  wire                                      residual_enable,
    input  wire                                      relu_enable,
    input  wire                                      pooling_enable,
    // 최대 풀링을 켰을 때 한 창에 모을 유효 표본 수다. R7 명령표에서는 최대 풀링을 끈다.
    input  wire [BITWIDTH_POOLING_ITERATION-1:0]     pooling_iteration,
    input  wire                                      gap_enable,
    // GAP 창은 한 채널의 출력 높이 × 너비다. 채널을 바깥 루프로 돌려 같은 채널의 픽셀이 잇달아 온다.
    input  wire [BITWIDTH_GAP_ITERATION-1:0]         gap_iteration,

    // ready는 없다. in_enable이 1인 에지마다 한 칸을 받는다. 탭이면 in_data는 FB 값(패딩이면 0), 잔차 칸이면 RB 값이다.
    input  wire                                      in_enable,
    input  wire [BITWIDTH-1:0]                       in_data,
    input  wire [BITWIDTH-1:0]                       kernel_data,
    input  wire [BITWIDTH-1:0]                       bias_data,

    output reg                                       out_enable,
    output reg  [BITWIDTH-1:0]                       out_data
);

    // 단 사이 연결
    // 입력 쪽 LAST는 출력 한 점의 마지막 곱셈 탭을 뜻한다. MAC 결과 valid나 AXI 패킷의 TLAST가 아니다.
    wire                       mac_last_input;
    wire                       mac_valid, residual_valid, relu_valid, pooling_valid, gap_valid;
    wire signed [BITWIDTH-1:0] mac_data, residual_data, relu_data, pooling_data, gap_data;

    // 잔차 대기와 지연선
    reg                        waiting_for_skip;
    reg  [6:0]                 skip_valid_pipe;
    reg  [BITWIDTH-1:0]        skip0, skip1, skip2, skip3, skip4, skip5, skip6;
    wire                       use_residual;
    wire                       skip_valid;
    wire                       residual_in_valid;

    // 연속 대입
    // MAC과 잔차를 함께 켠 명령만 N개 탭 뒤에 같은 좌표의 단축 경로 값 한 칸을 더 받는다.
    assign use_residual      = mac_enable && residual_enable;
    // 마지막 탭 다음의 첫 유효 칸이 잔차다. 중간에 in_enable=0인 공백이 있어도 기다린다.
    assign skip_valid        = waiting_for_skip && in_enable;
    // 잔차를 더할 때는 MAC valid가 아니라 7단을 통과한 잔차 valid에 맞춰 보관 중인 mac_data를 쓴다.
    assign residual_in_valid = use_residual ? skip_valid_pipe[6] : mac_valid;

    // synthesis translate_off
    initial begin
        // R7은 한 클럭에 한 탭만 받으므로 병렬 레인 수를 바꾼 설정은 모의실험에서 거부한다.
        if (PARALLEL_PC != 1 || PARALLEL_PF != 1)
            $fatal(1, "The reference core supports one lane");
    end
    // synthesis translate_on

    // 잔차 대기와 지연선
    always @(posedge clk) begin
        if (!nrst) begin
            waiting_for_skip <= 0;
            skip_valid_pipe  <= 0;
        end else begin
            // 잔차 한 칸을 받았으면 다음 유효 칸부터 다시 MAC 탭으로 받는다.
            if (skip_valid) waiting_for_skip <= 0;
            // 마지막 탭을 받은 에지에 대기 표시를 세운다. 입력이 비면 두 조건 모두 거짓이라 표시가 유지된다.
            else if (use_residual && mac_last_input) waiting_for_skip <= 1;
            // skip0에 들어간 값과 함께 valid도 한 칸씩 이동한다. 6번 비트와 skip6이 같은 표본이다.
            skip_valid_pipe <= {skip_valid_pipe[5:0], skip_valid};
        end
    end

    always @(posedge clk) begin
        // 매 클럭 이동하므로 공백의 데이터도 섞이지만 skip_valid_pipe가 1인 자리만 읽는다.
        skip0 <= in_data;
        skip1 <= skip0;
        skip2 <= skip1;
        skip3 <= skip2;
        skip4 <= skip3;
        skip5 <= skip4;
        skip6 <= skip5;
    end

    // 후처리 체인
    mac_accumulate #(
        .BITWIDTH               (BITWIDTH),
        .BITWIDTH_MAC_ITERATION (BITWIDTH_MAC_ITERATION),
        // 입력과 가중치의 소수부는 각각 10비트다. 저장 정수 1024가 실제 값 1이다.
        .INPUT_FRAC_BITS        (10)
    ) u_mac (
        .clk             (clk),
        .nrst            (nrst),
        .enable          (mac_enable),
        .iteration       (mac_iteration),
        // 잔차를 기다리는 동안은 MAC 입력을 막아 RB 값을 다음 출력점의 첫 곱으로 세지 않는다.
        .in_enable       (in_enable && !waiting_for_skip),
        .in_data         (in_data),
        .kernel_data     (kernel_data),
        .bias_data       (bias_data),
        // 마지막 입력 탭을 받은 에지와 누산·반올림이 끝나 mac_valid가 서는 에지를 구분한다.
        .last_input      (mac_last_input),
        .out_enable      (mac_valid),
        .out_data        (mac_data)
    );

    residual #(.BITWIDTH(BITWIDTH)) u_residual (
        .clk        (clk),
        .nrst       (nrst),
        .enable     (use_residual),
        .in_enable  (residual_in_valid),
        .in_data    (mac_data),
        // 전용 입력 포트 없이 in_data로 받은 잔차를 이 포트에서 같은 출력점의 MAC 결과에 합친다.
        .skip_data  (skip6),
        .out_enable (residual_valid),
        .out_data   (residual_data)
    );

    relu #(.BITWIDTH(BITWIDTH)) u_relu (
        .clk        (clk),
        .nrst       (nrst),
        .enable     (relu_enable),
        // 잔차를 더하고 포화한 뒤 ReLU를 적용해야 음수인 단축 경로 값도 먼저 합에 반영된다.
        .in_enable  (residual_valid),
        .in_data    (residual_data),
        .out_enable (relu_valid),
        .out_data   (relu_data)
    );

    pooling #(
        .BITWIDTH                   (BITWIDTH),
        .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION)
    ) u_pooling (
        .clk        (clk),
        .nrst       (nrst),
        .enable     (pooling_enable),
        .iteration  (pooling_iteration),
        .in_enable  (relu_valid),
        .in_data    (relu_data),
        .out_enable (pooling_valid),
        .out_data   (pooling_data)
    );

    general_average_pooling #(
        .BITWIDTH               (BITWIDTH),
        .BITWIDTH_GAP_ITERATION (BITWIDTH_GAP_ITERATION)
    ) u_gap (
        .clk        (clk),
        .nrst       (nrst),
        .enable     (gap_enable),
        .iteration  (gap_iteration),
        // 최대 풀링 출력을 낼 때만 GAP의 공간 표본이 하나 늘어난다. 공백은 창 길이에 포함되지 않는다.
        .in_enable  (pooling_valid),
        .in_data    (pooling_data),
        .out_enable (gap_valid),
        .out_data   (gap_data)
    );

    always @* begin
        // 별도 출력 레지스터가 없다. GAP의 결과와 valid가 그대로 코어 밖으로 나간다.
        out_enable = gap_valid;
        out_data   = gap_data;
    end
endmodule
