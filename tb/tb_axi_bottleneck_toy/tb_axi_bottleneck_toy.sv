// 작은 toy 모델로 AXI 제어부터 결과 스트림까지 검증하는 UVM 최상위 테스트벤치다.
module tb_axi_bottleneck_toy;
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
    // AXI-Lite로 명령을 쓰고 상태를 읽는다. 특징값·커널·바이어스는 각각 별도 스트림으로 보낸다.
    axi_lite_if ctrl         (clk, nrst);
    axis_if     feature_axis (clk, nrst);
    axis_if     kernel_axis  (clk, nrst);
    axis_if     bias_axis    (clk, nrst);
    axis_if     output_axis  (clk, nrst);

    // --------------------------------
    // Continuous drive and clock
    // --------------------------------
    // UVM이 reset_request를 1로 쓰면 DUT와 모든 에이전트가 보는 nrst는 0이 된다.
    assign nrst = !ctrl.reset_request;

    // All input words carry two valid bytes.
    assign feature_axis.tkeep = 2'b11;
    assign kernel_axis.tkeep  = 2'b11;
    assign bias_axis.tkeep    = 2'b11;

    // #1은 반 주기다. Toy 시퀀스의 대기와 PERF는 상승 에지 사이의 한 주기(2 ns)를 기준으로 센다.
    always #1 clk = ~clk;

    // --------------------------------
    // DUT port map
    // --------------------------------
    // RTL에서는 toy용 메모리 크기를 지정하고, 합성 후에는 이미 크기가 정해진 DUT를 그대로 연결한다.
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
        // 9·12·3은 특징 맵·커널·바이어스의 주소 폭이다. 예를 들어 특징 맵 주소 9비트는 뱅크당 512워드를 가리킨다.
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
        // 마지막 로짓을 내놓았어도 출력 에이전트가 READY를 올려야 TLAST가 붙은 워드가 수락된다.
        .m_axis_output_tready  (output_axis.tready)
    );

    // --------------------------------
    // Model setup and UVM configuration
    // --------------------------------

    initial begin : configure_test
        model_run_config cfg;
        string tb_dir;

        if (!$value$plusargs("TB_DIR=%s", tb_dir)) tb_dir = ".";
        // 이 top은 Toy의 5개 명령과 로짓 3개를 검사한다. 아래 timeout은 기대 실행 시간이 아니라 대기 한도다.
        cfg = build_model_config(model_data_dir(tb_dir));
        cfg.timeout_cycles = TIMEOUT_CYCLES;

        // 모델 경로와 제한 주기를 UVM에 넘긴다. 공통 스코어보드는 전송 수·TLAST와 부동소수점 기준 대비 로짓 SNR을 검사한다.
        uvm_config_db#(model_run_config)::set(null, "uvm_test_top", "run_cfg", cfg);
        // ctrl*에는 제어 드라이버와 모니터가 함께 걸린다. 아래 네 스트림은 같은 vif 키를 쓰되 각자 다른 경로로 구분한다.
        uvm_config_db#(virtual axi_lite_if)::set(null, "uvm_test_top.env.ctrl*", "vif", ctrl);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.feature*", "vif", feature_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.kernel*", "vif", kernel_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.bias*", "vif", bias_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.output*", "vif", output_axis);
        // 공통 테스트가 DUT를 리셋한 뒤 Toy 계획을 실행한다. 마지막 로짓 뒤에도 READY를 다시 열어 추가 전송이 없는지 본다.
        run_test("model_inference_test");
    end

    // --------------------------------
    // Watchdog
    // --------------------------------
    initial begin
        // UVM에 넘긴 주기 제한과 별도로 테스트 전체가 끝나지 않는 경우를 잡는다.
        #10000ms;
        $fatal(1, "Simulation watchdog timed out");
    end
endmodule
