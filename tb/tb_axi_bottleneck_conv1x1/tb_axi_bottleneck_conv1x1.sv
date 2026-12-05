module tb_axi_bottleneck_conv1x1;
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
    // UVM이 reset_request를 내리면 nrst가 1이 되고, 드라이버는 다음 하강 에지에서 요청을 시작한다.
    assign nrst = !ctrl.reset_request;

    // All input words carry two valid bytes.
    // 16비트 입력 한 워드는 두 바이트 모두 유효하다. 입력 TKEEP는 DUT에 보내지 않고 TB 모니터에 이 값으로 보인다.
    assign feature_axis.tkeep = 2'b11;
    assign kernel_axis.tkeep  = 2'b11;
    assign bias_axis.tkeep    = 2'b11;

    // #10은 반 주기라 상승 에지 간격은 20 ns다. 아래 전송 제한은 ns가 아니라 기다린 클럭 수다.
    always #10 clk = ~clk;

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
        // RTL 시험의 9·12·3은 특징 맵·커널·바이어스 주소 폭이다. 합성 후에는 위 조건문이 파라미터 재지정을 뺀다.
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
        // 입력과 반대로 결과 READY는 TB가 낸다. 마지막 출력 워드에 TLAST가 없으면 수신기가 그 워드를 수락하지 않는다.
        .m_axis_output_tready  (output_axis.tready)
    );

    // --------------------------------
    // Model setup and UVM configuration
    // --------------------------------

    initial begin : configure_test
        model_run_config cfg;
        string tb_dir;

        if (!$value$plusargs("TB_DIR=%s", tb_dir)) tb_dir = ".";
        // 8×8×3 INPUT은 Toy와 같지만 다음 명령은 1×1 합성곱 결과 출력이다. R7 Toy 표는 SKIP_CONV를 기대하므로 미지원이다.
        cfg = build_model_config(model_data_dir(tb_dir));
        cfg.timeout_cycles = TIMEOUT_CYCLES;

        uvm_config_db#(model_run_config)::set(null, "uvm_test_top", "run_cfg", cfg);
        // ctrl* 경로 덕분에 제어 드라이버와 모니터가 같은 핀을 쓴다. 스트림 vif는 아래에서 포트별로 나눠 등록한다.
        uvm_config_db#(virtual axi_lite_if)::set(null, "uvm_test_top.env.ctrl*", "vif", ctrl);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.feature*", "vif", feature_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.kernel*", "vif", kernel_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.bias*", "vif", bias_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.output*", "vif", output_axis);
        // 이 호출은 공통 테스트를 시작할 뿐이다. 실제로 보내는 것은 위 cfg의 INPUT과 1×1 결과 출력 명령 두 개다.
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
