module tb_axi_bottleneck_conv3x3;
    localparam int TIMEOUT_CYCLES = 100_000;
    import uvm_pkg::*;
    import model_contract_pkg::*;
    import tb_axi_bottleneck_pkg::*;
    import model_pkg::*;

    // --------------------------------
    // Clock and reset
    // --------------------------------
    logic clk = 0;
    wire nrst;

    // --------------------------------
    // Bus interfaces
    // --------------------------------
    axi_lite_if ctrl         (clk, nrst);
    axis_if     feature_axis (clk, nrst);
    axis_if     kernel_axis  (clk, nrst);
    axis_if     bias_axis    (clk, nrst);
    axis_if     output_axis  (clk, nrst);

    // --------------------------------
    // Continuous drive and clock
    // --------------------------------
    // #1은 반 주기라 상승 에지 간격은 2 ns다. UVM이 reset_request를 올리면 nrst가 0이 되어 전송을 세지 않는다.
    assign nrst = !ctrl.reset_request;

    // All input words carry two valid bytes.
    assign feature_axis.tkeep = 2'b11;
    assign kernel_axis.tkeep  = 2'b11;
    assign bias_axis.tkeep    = 2'b11;

    always #1 clk = ~clk;

    // --------------------------------
    // DUT port map
    // --------------------------------
    axi_bottleneck
`ifndef TB_CORE_POST_SYNTHESIS
    #(
        .CONFIG_DATA_BITWIDTH      (6),
        .BITWIDTH_MAC_ITERATION     (16),
        .BITWIDTH_POOLING_ITERATION (16),
        .BITWIDTH_GAP_ITERATION     (16),
        .PARALLEL_PC                (1),
        .PARALLEL_PF                (1),
        .AXI_LITE_ADDR_WIDTH        (32),
        .AXI_LITE_DATA_WIDTH        (32),
        .CONFIG_DEFAULT             ('0),
        // 아래 값은 특징 맵·커널·바이어스 주소 폭이다. RTL 인스턴스에만 적용하고 합성 후 DUT에는 다시 지정하지 않는다.
        .BRAM_FEATRE_CAPACITY       (9),
        .BRAM_KERNEL_CAPACITY       (12),
        .BRAM_BIAS_CAPACITY         (3),
        .ADDR_BITWIDTH               (3)
    )
`endif
    dut (
        .s_axi_aclk            (clk),
        .s_axi_aresetn         (nrst),

        // AXI-Lite write address
        .s_axi_awaddr          (ctrl.awaddr),
        .s_axi_awprot          (ctrl.awprot),
        .s_axi_awvalid         (ctrl.awvalid),
        .s_axi_awready         (ctrl.awready),

        // AXI-Lite write data
        .s_axi_wdata           (ctrl.wdata),
        .s_axi_wstrb           (ctrl.wstrb),
        .s_axi_wvalid          (ctrl.wvalid),
        .s_axi_wready          (ctrl.wready),

        // AXI-Lite write response
        .s_axi_bresp           (ctrl.bresp),
        .s_axi_bvalid          (ctrl.bvalid),
        .s_axi_bready          (ctrl.bready),

        // AXI-Lite read address
        .s_axi_araddr          (ctrl.araddr),
        .s_axi_arprot          (ctrl.arprot),
        .s_axi_arvalid         (ctrl.arvalid),
        .s_axi_arready         (ctrl.arready),

        // AXI-Lite read data and response
        .s_axi_rdata           (ctrl.rdata),
        .s_axi_rresp           (ctrl.rresp),
        .s_axi_rvalid          (ctrl.rvalid),
        .s_axi_rready          (ctrl.rready),

        // Feature input DMA
        .s_axis_feature_tdata  (feature_axis.tdata),
        .s_axis_feature_tvalid (feature_axis.tvalid),
        .s_axis_feature_tlast  (feature_axis.tlast),
        .s_axis_feature_tready (feature_axis.tready),

        // Kernel input DMA
        .s_axis_kernel_tdata   (kernel_axis.tdata),
        .s_axis_kernel_tvalid  (kernel_axis.tvalid),
        .s_axis_kernel_tlast   (kernel_axis.tlast),
        // 커널 워드는 kernel_axis의 VALID와 이 READY가 함께 1인 상승 에지에만 넘어간다. 바이어스 수락과는 별개다.
        .s_axis_kernel_tready  (kernel_axis.tready),

        // Bias input DMA
        .s_axis_bias_tdata     (bias_axis.tdata),
        .s_axis_bias_tvalid    (bias_axis.tvalid),
        .s_axis_bias_tlast     (bias_axis.tlast),
        .s_axis_bias_tready    (bias_axis.tready),

        // Result output DMA
        .m_axis_output_tdata   (output_axis.tdata),
        .m_axis_output_tkeep   (output_axis.tkeep),
        .m_axis_output_tvalid  (output_axis.tvalid),
        .m_axis_output_tlast   (output_axis.tlast),
        // 결과는 TB가 READY를 주는 쪽이다. 이 계획이 기대하는 출력은 분류 로짓이 아니라 4×4×2 특징 맵 32워드다.
        .m_axis_output_tready  (output_axis.tready)
    );

    // --------------------------------
    // Model setup and UVM configuration
    // --------------------------------

    initial begin : configure_test
        model_run_config cfg;
        string tb_dir;

        if (!$value$plusargs("TB_DIR=%s", tb_dir)) tb_dir = ".";
        // 4×4×2 INPUT 뒤에 3×3·stride 1 합성곱 결과를 바로 받는 비교용 계획이다. 첫 INPUT부터 R7 고정 표와 달라 미지원이다.
        cfg = build_model_config(model_data_dir(tb_dir));
        cfg.timeout_cycles = TIMEOUT_CYCLES;

        uvm_config_db#(model_run_config)::set(null, "uvm_test_top", "run_cfg", cfg);
        // ctrl*은 제어 드라이버와 모니터에 같은 vif를 준다. 출력 에이전트는 별도 경로에서 output_axis를 받는다.
        uvm_config_db#(virtual axi_lite_if)::set(null, "uvm_test_top.env.ctrl*", "vif", ctrl);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.feature*", "vif", feature_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.kernel*", "vif", kernel_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.bias*", "vif", bias_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.output*", "vif", output_axis);
        // 공통 테스트는 여기서 등록한 3×3·stride 1 계획으로 상태와 전송을 검사한다. 호출 자체가 통과 표시는 아니다.
        run_test("model_inference_test");
    end

    // --------------------------------
    // Watchdog
    // --------------------------------
    initial begin
        #10000ms;
        $fatal(1, "Simulation watchdog timed out");
    end
endmodule
