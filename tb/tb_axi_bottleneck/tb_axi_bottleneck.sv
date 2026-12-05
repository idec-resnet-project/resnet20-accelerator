// 모델 추론용 UVM 환경을 실제 AXI 병목 블록에 연결하는 최상위 테스트벤치다.
module tb_axi_bottleneck;
    import "DPI-C" function real c_timer();
    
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
    // 레지스터 설정·상태 조회는 AXI-Lite가 맡고, 특징값·커널·바이어스 입력과 결과 출력은 개별 스트림으로 나눈다.
    axi_lite_if ctrl         (clk, nrst);
    axis_if     feature_axis (clk, nrst);
    axis_if     kernel_axis  (clk, nrst);
    axis_if     bias_axis    (clk, nrst);
    axis_if     output_axis  (clk, nrst);

    // --------------------------------
    // Continuous drive and clock
    // --------------------------------
    // 테스트가 reset_request를 올리면 DUT와 네 스트림이 함께 리셋된다. 해제 시점은 top의 지연문이 아니라 UVM 테스트가 정한다.
    assign nrst = !ctrl.reset_request;

    // All input words carry two valid bytes.
    // DUT 입력에는 TKEEP 핀이 없다. 모니터가 보는 입력 쪽 TKEEP만 두 바이트 모두 유효한 값으로 고정한다.
    assign feature_axis.tkeep = 2'b11;
    assign kernel_axis.tkeep  = 2'b11;
    assign bias_axis.tkeep    = 2'b11;

    always #10 clk = ~clk;

    // --------------------------------
    // DUT port map
    // --------------------------------
    // Select the DUT here. The dummy initializes its model backend internally.
    // axi_bottleneck_dummy dut (
    axi_bottleneck 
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
        // 아래 14·16·6은 합성 기본값과 같은 특징 맵·커널·바이어스 메모리의 주소 폭이다. 각 패킷의 워드 수를 여기서 정하지 않는다.
        .BRAM_FEATRE_CAPACITY       (14),
        .BRAM_KERNEL_CAPACITY       (16),
        .BRAM_BIAS_CAPACITY         (6),
        .ADDR_BITWIDTH               (6)
    ) dut (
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
        // 출력에서만 TB가 READY를 구동한다. DUT가 로짓을 제시해도 이 신호가 0이면 그 클럭에는 받지 않는다.
        .m_axis_output_tready  (output_axis.tready)
    );

    // --------------------------------
    // Model setup and UVM configuration
    // --------------------------------

    initial begin : configure_test
        model_run_config cfg;
        string tb_dir;

        // 모델 데이터 경로에서 실행 구성을 만들고 상태 레지스터를 매 클록 대신 256주기 간격으로 조회하도록 설정한다.
        if (!$value$plusargs("TB_DIR=%s", tb_dir)) tb_dir = ".";
        cfg = build_model_config(model_data_dir(tb_dir));
        // 20 ns는 이 TB의 한 주기다. 도감의 100 MHz 환산 시간은 여기서 센 클럭 수를 기준으로 별도 계산한다.
        cfg.clock_period_ns = 20;
        // 첫 조회는 바로 하고, 완료되지 않았을 때만 다음 읽기 전에 256클럭을 기다린다.
        cfg.status_poll_gap_cycles = 256;

        // UVM 에이전트는 이 인터페이스로 DUT를 구동·관측한다. 스코어보드는 전송 수와 TLAST, 결과 로짓의 SNR을 검사한다.
        uvm_config_db#(model_run_config)::set(null, "uvm_test_top", "run_cfg", cfg);
        // ctrl*은 제어 에이전트 아래의 드라이버와 모니터까지 가리킨다. 둘 다 위에 포트 연결한 같은 ctrl 인스턴스를 받는다.
        uvm_config_db#(virtual axi_lite_if)::set(null, "uvm_test_top.env.ctrl*", "vif", ctrl);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.feature*", "vif", feature_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.kernel*", "vif", kernel_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.bias*", "vif", bias_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.output*", "vif", output_axis);
        // 등록한 ResNet-20 계획을 공통 테스트가 실행한다. 레지스터 DONE뿐 아니라 마지막 로짓 수신과 추가 워드 검사까지 기다린다.
        run_test("model_inference_test");
    end

    // --------------------------------
    // Watchdog and model cleanup
    // --------------------------------
    initial begin
        int log_stop_triger = 900000000;
        int log_scale       = 10000000;
        real st, et, eta_s, eta_m, eta_h;

        // 진행률은 기능 판정이 아니다. 정해 둔 시뮬레이션 시간 안에 테스트가 끝나지 않으면 실패한다.
        st = c_timer();
        for (int percent = log_scale; percent <= log_stop_triger+1; percent = percent + log_scale) begin
            #(log_scale * 1ns);
            
            et = c_timer();
            eta_s = (et - st) * (log_stop_triger - percent) / percent / 60;

            $display("[progress] %6.2f%% (%dns) | remain %.1f min (total %.1fmin)", 100.0 * percent / log_stop_triger, percent, eta_s, (et - st)/60);                   $fflush();
        end

        $display("");  // 타임아웃 메시지는 다음 줄에 출력
        $fatal(1, "Simulation watchdog timed out");
    end

endmodule
