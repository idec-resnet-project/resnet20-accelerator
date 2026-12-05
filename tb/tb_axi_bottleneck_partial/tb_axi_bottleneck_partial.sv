module tb_axi_bottleneck_partial;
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
    axi_lite_if ctrl         (clk, nrst);
    axis_if     feature_axis (clk, nrst);
    axis_if     kernel_axis  (clk, nrst);
    axis_if     bias_axis    (clk, nrst);
    axis_if     output_axis  (clk, nrst);

    // --------------------------------
    // Continuous drive and clock
    // --------------------------------
    // #1마다 클럭이 반전되고 reset_request는 반전돼 nrst에 들어간다. 첫 전송은 UVM이 이 리셋을 해제한 뒤 시작한다.
    assign nrst = !ctrl.reset_request;

    // All input words carry two valid bytes.
    assign feature_axis.tkeep = 2'b11;
    assign kernel_axis.tkeep  = 2'b11;
    assign bias_axis.tkeep    = 2'b11;

    always #1 clk = ~clk;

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
        // 18·24·6은 이 비교용 구성의 메모리 주소 폭이다. 주소를 넓혀도 R7 컨트롤러의 시작 명령표가 바뀌지는 않는다.
        .BRAM_FEATRE_CAPACITY       (18),
        .BRAM_KERNEL_CAPACITY       (24),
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
        // 커널의 READY는 DUT에서 TB로 돌아온다. 특징 맵이나 바이어스 포트가 READY여도 커널 워드가 수락된 것은 아니다.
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
        // 결과 데이터와 TLAST는 DUT가, READY는 수신 에이전트가 구동한다. 둘 사이에 실제 DMA는 없다.
        .m_axis_output_tready  (output_axis.tready)
    );

    // --------------------------------
    // Model setup and UVM configuration
    // --------------------------------

    initial begin : configure_test
        model_run_config cfg;
        string tb_dir;

        if (!$value$plusargs("TB_DIR=%s", tb_dir)) tb_dir = ".";
        // 비교용 partial은 마지막 블록의 8×8×64 특징 맵을 첫 INPUT으로 넣는다. R7의 고정 첫 행과 달라 전체 추론 통과 사례가 아니다.
        cfg = build_model_config(model_data_dir(tb_dir));

        uvm_config_db#(model_run_config)::set(null, "uvm_test_top", "run_cfg", cfg);
        // ctrl* 아래의 드라이버와 모니터는 같은 ctrl 핀을 쓴다. 각 스트림도 포트 이름별 경로에 따로 등록한다.
        uvm_config_db#(virtual axi_lite_if)::set(null, "uvm_test_top.env.ctrl*", "vif", ctrl);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.feature*", "vif", feature_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.kernel*", "vif", kernel_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.bias*", "vif", bias_axis);
        uvm_config_db#(virtual axis_if)::set(null, "uvm_test_top.env.output*", "vif", output_axis);
        // 테스트 클래스는 전체 추론과 같아도 실행할 명령은 위에서 넘긴 partial 계획이다.
        run_test("model_inference_test");
    end

    // --------------------------------
    // Watchdog
    // --------------------------------
    initial begin
        int log_stop_triger = 83000000;
        int log_scale       = 1000000;
        real st, et, eta_s, eta_m, eta_h;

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
