// ============================================================================
// AXI wrapper: AXI-Lite command/status register + AXI-Stream DMA ports.
// Port list matches tb/libs/uvm/axi_bottleneck_small_tb.svh (toy TB).
// ============================================================================
// AXI-Lite는 명령과 상태를 주고받고, 실제 입력과 결과는 별도의 AXI-Stream으로 전송한다.
module axi_bottleneck #(
    localparam integer BITWIDTH                   = 16,
    parameter integer  CONFIG_DATA_BITWIDTH       = 6,
    parameter integer  BITWIDTH_MAC_ITERATION     = 16,
    parameter integer  BITWIDTH_POOLING_ITERATION = 16,
    parameter integer  BITWIDTH_GAP_ITERATION     = 16,
    // parallelism
    parameter integer  PARALLEL_PC                = 1,
    parameter integer  PARALLEL_PF                = 1,
    // AXI4-Lite
    parameter integer  AXI_LITE_ADDR_WIDTH        = 32,
    parameter integer  AXI_LITE_DATA_WIDTH        = 32,
    parameter [31:0]   CONFIG_DEFAULT             = '0,
    // Buffer address widths. Each RAM stores 2**width words.
    parameter integer  BRAM_FEATRE_CAPACITY       = 14,
    parameter integer  BRAM_KERNEL_CAPACITY       = 16,
    parameter integer  BRAM_BIAS_CAPACITY         = 6,
    parameter integer  ADDR_BITWIDTH              = 3
)(
    input  wire                             s_axi_aclk,
    input  wire                             s_axi_aresetn,

    // AXI4-Lite
    input  wire [AXI_LITE_ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [2:0]                       s_axi_awprot,
    input  wire                             s_axi_awvalid,
    output wire                             s_axi_awready,
    input  wire [AXI_LITE_DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [AXI_LITE_DATA_WIDTH/8-1:0] s_axi_wstrb,
    input  wire                             s_axi_wvalid,
    output wire                             s_axi_wready,
    output wire [1:0]                       s_axi_bresp,
    output wire                             s_axi_bvalid,
    input  wire                             s_axi_bready,
    input  wire [AXI_LITE_ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [2:0]                       s_axi_arprot,
    input  wire                             s_axi_arvalid,
    output wire                             s_axi_arready,
    output wire [AXI_LITE_DATA_WIDTH-1:0]   s_axi_rdata,
    output wire [1:0]                       s_axi_rresp,
    output wire                             s_axi_rvalid,
    input  wire                             s_axi_rready,

    // IDMA feature
    input  wire [BITWIDTH-1:0]              s_axis_feature_tdata,
    input  wire                             s_axis_feature_tvalid,
    input  wire                             s_axis_feature_tlast,
    output wire                             s_axis_feature_tready,
    // IDMA kernel
    input  wire [BITWIDTH-1:0]              s_axis_kernel_tdata,
    input  wire                             s_axis_kernel_tvalid,
    input  wire                             s_axis_kernel_tlast,
    output wire                             s_axis_kernel_tready,
    // IDMA bias
    input  wire [BITWIDTH-1:0]              s_axis_bias_tdata,
    input  wire                             s_axis_bias_tvalid,
    input  wire                             s_axis_bias_tlast,
    output wire                             s_axis_bias_tready,
    // ODMA
    output wire [BITWIDTH-1:0]              m_axis_output_tdata,
    output wire [BITWIDTH/8-1:0]            m_axis_output_tkeep,
    output wire                             m_axis_output_tvalid,
    input  wire                             m_axis_output_tready,
    output wire                             m_axis_output_tlast
);

    // ----------------------------------------
    // 선언
    // ----------------------------------------
    // 리셋 동기화
    (* ASYNC_REG = "TRUE" *)
    reg  [1:0]                     io_sync = 2'b00;
    (* ASYNC_REG = "TRUE", DONT_TOUCH = "TRUE" *)
    reg                            rst_n_sync = 1'b0;

    // 연산부 스트림 핸드셰이크
    wire                           result_valid;
    wire                           feature_ready;
    wire                           kernel_ready;
    wire                           bias_ready;

    // AXI-Lite 명령 / 상태
    wire [AXI_LITE_DATA_WIDTH-1:0] cfg;
    wire                           cfg_enable;
    wire [3:0]                     cfg_response;

    // ----------------------------------------
    // 출력 / 핸드셰이크 assign
    // ----------------------------------------
    // 16비트 결과 한 워드는 항상 두 바이트 모두 유효하므로 TKEEP는 2'b11이다.
    assign m_axis_output_tkeep   = '1;
    // 외부 리셋을 걸면 클럭을 기다리지 않고 TVALID를 내린다. 정체 중이던 결과가 유효한 전송으로 보이지 않게 한다.
    assign m_axis_output_tvalid  = io_sync[1] && result_valid;
    // 해제 직전까지 남은 ready가 실제로 수락하지 않은 입력 전송으로 보이지 않게 한다.
    assign s_axis_feature_tready = rst_n_sync && feature_ready;
    assign s_axis_kernel_tready  = rst_n_sync && kernel_ready;
    assign s_axis_bias_tready    = rst_n_sync && bias_ready;

    // ----------------------------------------
    // 리셋 동기화
    // ----------------------------------------
    // Reset consumers, including the BRAMs, still sample reset only on the clock edge.
    // 외부 리셋을 두 번 샘플링한 뒤 레지스터와 연산부에 같은 리셋을 공급한다.
    // 리셋 표시는 즉시 내리고 해제만 두 클럭 늦춰야, 정지 중이던 출력이 초기화 전에 다시 보이지 않는다.
    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) io_sync <= 2'b00;
        else                io_sync <= {io_sync[0], 1'b1};
    end

    // BRAM 제어에는 비동기 clear가 없는 별도 2단째 FF만 사용한다. 두 경로의 해제 에지는 같다.
    always @(posedge s_axi_aclk) begin
        rst_n_sync <= io_sync[0];
    end

    // ----------------------------------------
    // AXI-Lite command / status register
    // ----------------------------------------
    // 명령 쓰기는 cfg와 한 클럭 펄스로 전달하고, 상태 읽기는 컨트롤러의 cfg_response를 돌려준다.
    axi_lite_reg #(
        .AXI_LITE_ADDR_WIDTH (AXI_LITE_ADDR_WIDTH),
        .AXI_LITE_DATA_WIDTH (AXI_LITE_DATA_WIDTH),
        .DEFAULT             (CONFIG_DEFAULT)
    ) u_axi_lite_reg (
        .s_axi_aclk    (s_axi_aclk),
        .s_axi_aresetn (rst_n_sync),
        // PS가 AW로 주소를 먼저 보내고 W로 데이터와 바이트 마스크를 보낸다. READY는 레지스터에서 PS로 돌아간다.
        .s_axi_awaddr  (s_axi_awaddr),
        .s_axi_awprot  (s_axi_awprot),
        .s_axi_awvalid (s_axi_awvalid),
        .s_axi_awready (s_axi_awready),
        .s_axi_wdata   (s_axi_wdata),
        .s_axi_wstrb   (s_axi_wstrb),
        .s_axi_wvalid  (s_axi_wvalid),
        .s_axi_wready  (s_axi_wready),
        // 쓰기 응답은 B 채널로 돌아간다. 읽기는 별도 AR 채널로 주소를 받고 R 채널로 값을 돌려준다.
        .s_axi_bresp   (s_axi_bresp),
        .s_axi_bvalid  (s_axi_bvalid),
        .s_axi_bready  (s_axi_bready),
        .s_axi_araddr  (s_axi_araddr),
        .s_axi_arprot  (s_axi_arprot),
        .s_axi_arvalid (s_axi_arvalid),
        .s_axi_arready (s_axi_arready),
        .s_axi_rdata   (s_axi_rdata),
        .s_axi_rresp   (s_axi_rresp),
        .s_axi_rvalid  (s_axi_rvalid),
        .s_axi_rready  (s_axi_rready),
        // cfg_data와 cfg_write는 연산부로 향하고, cfg_status는 반대로 컨트롤러에서 와 읽기값 [31:28]에 들어간다.
        .cfg_data      (cfg),
        .cfg_write     (cfg_enable),
        .cfg_status    (cfg_response)
    );

    // ----------------------------------------
    // Top
    // ----------------------------------------
    // feature·kernel·bias는 각각 입력 스트림으로 받고, 결과 스트림은 수신 측 ready에 맞춰 내보낸다.
    top_bottleneck #(
        .BITWIDTH                   (BITWIDTH),
        .CONFIG_BITWIDTH            (AXI_LITE_DATA_WIDTH),
        .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
        .PARALLEL_PC                (PARALLEL_PC),
        .PARALLEL_PF                (PARALLEL_PF),
        .BRAM_FEATRE_CAPACITY       (BRAM_FEATRE_CAPACITY),
        .BRAM_KERNEL_CAPACITY       (BRAM_KERNEL_CAPACITY),
        .BRAM_BIAS_CAPACITY         (BRAM_BIAS_CAPACITY),
        .CONFIG_DATA_BITWIDTH       (CONFIG_DATA_BITWIDTH),
        .ADDR_BITWIDTH              (ADDR_BITWIDTH)
    ) u_top_bottleneck (
        .clk               (s_axi_aclk),
        .nrst              (rst_n_sync),
        .cfg               (cfg),
        .cfg_enable        (cfg_enable),
        .cfg_response      (cfg_response),
        // end_of_file은 래퍼 밖에 연결하지 않는다. 외부에서 마지막 결과를 구분하는 신호는 출력 TLAST다.
        .end_of_file       (),
        // 세 입력은 각각 VALID와 READY가 함께 1인 에지에 DATA와 LAST를 받는다. 내부 리셋 중에는 VALID도 막는다.
        .dma_feature_valid (rst_n_sync && s_axis_feature_tvalid),
        .dma_feature_ready (feature_ready),
        .dma_feature_last  (s_axis_feature_tlast),
        .dma_feature_data  (s_axis_feature_tdata),
        .dma_kernel_valid  (rst_n_sync && s_axis_kernel_tvalid),
        .dma_kernel_ready  (kernel_ready),
        .dma_kernel_last   (s_axis_kernel_tlast),
        .dma_kernel_data   (s_axis_kernel_tdata),
        .dma_bias_valid    (rst_n_sync && s_axis_bias_tvalid),
        .dma_bias_ready    (bias_ready),
        .dma_bias_last     (s_axis_bias_tlast),
        .dma_bias_data     (s_axis_bias_tdata),
        .dma_result_valid  (result_valid),
        // 출력 READY는 DMA에서 연산부로 돌아간다. 리셋 중에는 이쪽도 막아 밖에 보이지 않은 결과를 소비하지 않는다.
        .dma_result_ready  (io_sync[1] && m_axis_output_tready),
        .dma_result_last   (m_axis_output_tlast),
        .dma_result_data   (m_axis_output_tdata)
    );

endmodule
