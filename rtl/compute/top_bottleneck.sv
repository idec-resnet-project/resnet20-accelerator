// ============================================================================
// Step 3 Single MAC top: buffers + controller + core
//
//   DMA feature --> FB0 --+--> core in_data   (0 on padding taps, RB on shortcut slots)
//   DMA kernel  --> KB  --+--> core kernel_data
//   DMA bias    --> BB  --+--> core bias_data
//   core out_data --> FB[~cur] (main) or RB (skip) ; output commands are sent
//   from FB[~cur] to the result DMA.
// ============================================================================
// 컨트롤러가 주소와 타이밍을 정하고, 이 모듈이 DMA·BRAM·코어 사이의 실제 데이터 경로를 연결한다.
module top_bottleneck #(
    parameter integer BITWIDTH                   = 16,
    parameter integer CONFIG_BITWIDTH            = 32,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1,
    // Buffer address widths. Each RAM stores 2**width words.
    parameter integer BRAM_FEATRE_CAPACITY       = 14,
    parameter integer BRAM_KERNEL_CAPACITY       = 16,
    parameter integer BRAM_BIAS_CAPACITY         = 6,
    parameter integer CONFIG_DATA_BITWIDTH       = 6,
    parameter integer ADDR_BITWIDTH              = 3
)(
    input  wire                       clk,
    input  wire                       nrst,

    // Command register
    input  wire [CONFIG_BITWIDTH-1:0] cfg,
    input  wire                       cfg_enable,
    output wire [3:0]                 cfg_response,
    output wire                       end_of_file,

    // IDMA feature
    input  wire                       dma_feature_valid,
    output wire                       dma_feature_ready,
    input  wire                       dma_feature_last,
    input  wire [BITWIDTH-1:0]        dma_feature_data,
    // IDMA kernel
    input  wire                       dma_kernel_valid,
    output wire                       dma_kernel_ready,
    input  wire                       dma_kernel_last,
    input  wire [BITWIDTH-1:0]        dma_kernel_data,
    // IDMA bias
    input  wire                       dma_bias_valid,
    output wire                       dma_bias_ready,
    input  wire                       dma_bias_last,
    input  wire [BITWIDTH-1:0]        dma_bias_data,
    // ODMA output
    output wire                       dma_result_valid,
    input  wire                       dma_result_ready,
    output wire                       dma_result_last,
    output wire [BITWIDTH-1:0]        dma_result_data
);
    // --------------------------------
    // Buffer ports
    // --------------------------------
    wire                            fmem_wr_en, fmem_wr_bank, fmem_wr_dma, fmem_rd_bank;
    wire [BRAM_FEATRE_CAPACITY-1:0] fmem_wr_addr, fmem_rd_addr;
    wire [BITWIDTH-1:0]             fmem_rd_data [0:1];

    wire                            kmem_wr_en;
    wire [BRAM_KERNEL_CAPACITY-1:0] kmem_wr_addr, kmem_rd_addr;
    wire [BITWIDTH-1:0]             kmem_rd_data;

    wire                            bmem_wr_en;
    wire [BRAM_BIAS_CAPACITY-1:0]   bmem_wr_addr, bmem_rd_addr;
    wire [BITWIDTH-1:0]             bmem_rd_data;

    wire                            rmem_wr_en;
    wire [BRAM_FEATRE_CAPACITY-1:0] rmem_wr_addr, rmem_rd_addr;
    wire [BITWIDTH-1:0]             rmem_rd_data;

    // --------------------------------
    // Core control and data
    // --------------------------------
    wire                                  mac_enable, residual_enable, relu_enable;
    wire                                  pooling_enable, gap_enable;
    wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration;
    wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration;
    wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration;
    wire                                  in_enable, feed_pad, feed_skip;
    wire                                  out_enable;
    wire [BITWIDTH-1:0]                   core_out_data;

    // fmem_rd_bank is constant while a command runs, so it can select the
    // registered BRAM output directly.
    // 코어 입력은 패딩이면 0, shortcut 차례면 RB, 그 외에는 선택된 FB의 읽기 값이다. 결과 DMA도 같은 FB 읽기 포트를 쓴다.
    wire [BITWIDTH-1:0] feature_rd_data = fmem_rd_data[fmem_rd_bank];
    wire [BITWIDTH-1:0] core_in_data    = feed_pad  ? {BITWIDTH{1'b0}} :
                                          feed_skip ? rmem_rd_data : feature_rd_data;
    wire [BITWIDTH-1:0] fmem_wr_data    = fmem_wr_dma ? dma_feature_data : core_out_data;

    assign dma_result_data = feature_rd_data;

    // --------------------------------
    // Feature buffers FB0 / FB1
    // --------------------------------
    // 두 FB에는 같은 읽기 주소가 들어간다. 쓰기는 선택된 뱅크 한 곳에만 허용해 입력과 결과를 분리한다.
    for (genvar i = 0; i < 2; i++) begin : gen_feature_mem
        buffer #(
            .DEPTH    (BRAM_FEATRE_CAPACITY),
            .BITWIDTH (BITWIDTH)
        ) u_mem (
            .clka  (clk),
            .wea   (fmem_wr_en && (fmem_wr_bank == i)),
            .addra (fmem_wr_addr),
            .dina  (fmem_wr_data),
            .clkb  (clk),
            .addrb (fmem_rd_addr),
            .doutb (fmem_rd_data[i])
        );
    end

    // Kernel buffer
    // 커널과 바이어스는 별도 메모리에 적재하므로 코어는 같은 클럭에 현재 가중치와 출력 채널의 바이어스를 읽을 수 있다.
    buffer #(
        .DEPTH    (BRAM_KERNEL_CAPACITY),
        .BITWIDTH (BITWIDTH)
    ) u_kernel_mem (
        .clka  (clk),
        .wea   (kmem_wr_en),
        .addra (kmem_wr_addr),
        .dina  (dma_kernel_data),
        .clkb  (clk),
        .addrb (kmem_rd_addr),
        .doutb (kmem_rd_data)
    );

    // Bias buffer
    buffer #(
        .DEPTH    (BRAM_BIAS_CAPACITY),
        .BITWIDTH (BITWIDTH)
    ) u_bias_mem (
        .clka  (clk),
        .wea   (bmem_wr_en),
        .addra (bmem_wr_addr),
        .dina  (dma_bias_data),
        .clkb  (clk),
        .addrb (bmem_rd_addr),
        .doutb (bmem_rd_data)
    );

    // Residual buffer (shortcut feature)
    // RB는 skip 명령의 코어 출력을 보관했다가 이후 residual 연산의 shortcut 입력으로 돌려준다.
    buffer #(
        .DEPTH    (BRAM_FEATRE_CAPACITY),
        .BITWIDTH (BITWIDTH)
    ) u_residual_mem (
        .clka  (clk),
        .wea   (rmem_wr_en),
        .addra (rmem_wr_addr),
        .dina  (core_out_data),
        .clkb  (clk),
        .addrb (rmem_rd_addr),
        .doutb (rmem_rd_data)
    );

    // --------------------------------
    // Controller
    // --------------------------------
    // 컨트롤러는 DMA 핸드셰이크와 코어의 out_enable을 받아 버퍼 주소, 쓰기 허용, 입력 유효 시점을 결정한다.
    controller #(
        .CONFIG_BITWIDTH            (CONFIG_BITWIDTH),
        .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
        .BRAM_FEATRE_CAPACITY       (BRAM_FEATRE_CAPACITY),
        .BRAM_KERNEL_CAPACITY       (BRAM_KERNEL_CAPACITY),
        .BRAM_BIAS_CAPACITY         (BRAM_BIAS_CAPACITY),
        .CONFIG_DATA_BITWIDTH       (CONFIG_DATA_BITWIDTH),
        .ADDR_BITWIDTH              (ADDR_BITWIDTH)
    ) u_controller (
        .clk               (clk),
        .nrst              (nrst),
        .cfg               (cfg),
        .cfg_enable        (cfg_enable),
        .cfg_response_out  (cfg_response),
        .end_of_file       (end_of_file),
        .mac_enable        (mac_enable),
        .mac_iteration     (mac_iteration),
        .residual_enable   (residual_enable),
        .relu_enable       (relu_enable),
        .pooling_enable    (pooling_enable),
        .pooling_iteration (pooling_iteration),
        .gap_enable        (gap_enable),
        .gap_iteration     (gap_iteration),
        .in_enable         (in_enable),
        .feed_pad          (feed_pad),
        .feed_skip         (feed_skip),
        .out_enable        (out_enable),
        .dma_feature_valid (dma_feature_valid),
        .dma_feature_ready (dma_feature_ready),
        .dma_feature_last  (dma_feature_last),
        .dma_kernel_valid  (dma_kernel_valid),
        .dma_kernel_ready  (dma_kernel_ready),
        .dma_kernel_last   (dma_kernel_last),
        .dma_bias_valid    (dma_bias_valid),
        .dma_bias_ready    (dma_bias_ready),
        .dma_bias_last     (dma_bias_last),
        .dma_result_valid  (dma_result_valid),
        .dma_result_ready  (dma_result_ready),
        .dma_result_last   (dma_result_last),
        .fmem_wr_en        (fmem_wr_en),
        .fmem_wr_bank      (fmem_wr_bank),
        .fmem_wr_dma       (fmem_wr_dma),
        .fmem_wr_addr      (fmem_wr_addr),
        .fmem_rd_bank      (fmem_rd_bank),
        .fmem_rd_addr      (fmem_rd_addr),
        .kmem_wr_en        (kmem_wr_en),
        .kmem_wr_addr      (kmem_wr_addr),
        .kmem_rd_addr      (kmem_rd_addr),
        .bmem_wr_en        (bmem_wr_en),
        .bmem_wr_addr      (bmem_wr_addr),
        .bmem_rd_addr      (bmem_rd_addr),
        .rmem_wr_en        (rmem_wr_en),
        .rmem_wr_addr      (rmem_wr_addr),
        .rmem_rd_addr      (rmem_rd_addr)
    );

    // --------------------------------
    // Core
    // --------------------------------
    // 코어는 유효한 입력에 지정된 연산을 적용하고, 저장할 수 있는 결과를 out_data와 out_enable로 알린다.
    core #(
        .BITWIDTH                   (BITWIDTH),
        .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
        .PARALLEL_PC                (PARALLEL_PC),
        .PARALLEL_PF                (PARALLEL_PF)
    ) u_core (
        .clk               (clk),
        .nrst              (nrst),
        .mac_enable        (mac_enable),
        .mac_iteration     (mac_iteration),
        .residual_enable   (residual_enable),
        .relu_enable       (relu_enable),
        .pooling_enable    (pooling_enable),
        .pooling_iteration (pooling_iteration),
        .gap_enable        (gap_enable),
        .gap_iteration     (gap_iteration),
        .in_enable         (in_enable),
        .in_data           (core_in_data),
        .kernel_data       (kmem_rd_data),
        .bias_data         (bmem_rd_data),
        .out_enable        (out_enable),
        .out_data          (core_out_data)
    );

endmodule
