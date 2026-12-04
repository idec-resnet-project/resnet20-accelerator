
// 단일 레인에서 MAC, 잔차 덧셈, ReLU, 최대 풀링, 평균 풀링을 차례로 연결한다.
module core #(
    // Bitwidth
    parameter integer BITWIDTH                   = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    // Parallelism
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1
)(
    input  wire                                  clk,
    input  wire                                  nrst,

    // Configuration
    input  wire                                  mac_enable,
    input  wire [BITWIDTH_MAC_ITERATION-1:0]      mac_iteration,
    input  wire                                  residual_enable,
    input  wire                                  relu_enable,
    input  wire                                  pooling_enable,
    input  wire [BITWIDTH_POOLING_ITERATION-1:0]  pooling_iteration,
    input  wire                                  gap_enable,
    input  wire [BITWIDTH_GAP_ITERATION-1:0]      gap_iteration,

    // Input stream
    input  wire                                  in_enable,
    input  wire        [BITWIDTH-1:0]             in_data,
    input  wire        [BITWIDTH-1:0]             kernel_data,
    input  wire        [BITWIDTH-1:0]             bias_data,

    // Output stream
    output reg                                   out_enable,
    output reg         [BITWIDTH-1:0]             out_data
);
    wire mac_last_input;
    wire mac_valid, residual_valid, relu_valid, pooling_valid, gap_valid;
    wire signed [BITWIDTH-1:0] mac_data, residual_data, relu_data, pooling_data, gap_data;

    // synthesis translate_off
    initial begin
        if (PARALLEL_PC != 1 || PARALLEL_PF != 1)
            $fatal(1, "The reference core supports one lane");
    end
    // synthesis translate_on

    // --------------------------------
    // Align the MAC result and shortcut
    // --------------------------------
    // MAC과 잔차를 함께 쓸 때는 마지막 탭 뒤 첫 유효 입력을 다음 곱셈 대신 잔차 입력으로 받는다.
    wire use_residual = mac_enable && residual_enable;
    reg waiting_for_skip;
    wire skip_valid = waiting_for_skip && in_enable;
    reg [6:0] skip_valid_pipe;
    reg [BITWIDTH-1:0] skip0, skip1, skip2, skip3, skip4, skip5, skip6;
    // MAC holds its last output until the next completed point. The associated
    // shortcut is the next valid slot after its last tap (possibly after bubbles).
    // Seven shortcut registers align that slot with the finished LHS packed MAC.
    wire residual_in_valid = use_residual ? skip_valid_pipe[6] : mac_valid;
    // 입력 공백 동안은 잔차를 기다리고, 잔차가 들어오면 그 valid를 데이터와 함께 7단 지연시킨다.
    always @(posedge clk) begin
        if (!nrst) begin
            waiting_for_skip <= 0;
            skip_valid_pipe <= 0;
        end else begin
            if (skip_valid) waiting_for_skip <= 0;
            else if (use_residual && mac_last_input) waiting_for_skip <= 1;
            skip_valid_pipe <= {skip_valid_pipe[5:0], skip_valid};
        end
    end
    always @(posedge clk) begin
        skip0 <= in_data;
        skip1 <= skip0;
        skip2 <= skip1;
        skip3 <= skip2;
        skip4 <= skip3;
        skip5 <= skip4;
        skip6 <= skip5;
    end

    // --------------------------------
    // Reference datapath
    // --------------------------------
    mac_accumulate #(
        .BITWIDTH               (BITWIDTH),
        .BITWIDTH_MAC_ITERATION (BITWIDTH_MAC_ITERATION),
        .INPUT_FRAC_BITS        (10)
    ) u_mac (
        .clk             (clk),
        .nrst            (nrst),
        .enable          (mac_enable),
        .iteration       (mac_iteration),
        .in_enable       (in_enable && !waiting_for_skip),
        .in_data         (in_data),
        .kernel_data     (kernel_data),
        .bias_data       (bias_data),
        .last_input      (mac_last_input),
        .out_enable      (mac_valid),
        .out_data        (mac_data)
    );

    // 잔차를 더할 때는 지연된 잔차 valid에 맞춰 MAC이 보관 중인 결과를 읽는다.
    residual #(.BITWIDTH(BITWIDTH)) u_residual (
        .clk        (clk),
        .nrst       (nrst),
        .enable     (use_residual),
        .in_enable  (residual_in_valid),
        .in_data    (mac_data),
        .skip_data  (skip6),
        .out_enable (residual_valid),
        .out_data   (residual_data)
    );

    relu #(.BITWIDTH(BITWIDTH)) u_relu (
        .clk        (clk),
        .nrst       (nrst),
        .enable     (relu_enable),
        .in_enable  (residual_valid),
        .in_data    (residual_data),
        .out_enable (relu_valid),
        .out_data   (relu_data)
    );

    // 최대 풀링에서 나온 유효 결과만 평균 풀링의 표본으로 센다.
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
        .in_enable  (pooling_valid),
        .in_data    (pooling_data),
        .out_enable (gap_valid),
        .out_data   (gap_data)
    );

    always @* begin
        out_enable = gap_valid;
        out_data = gap_data;
    end
endmodule
