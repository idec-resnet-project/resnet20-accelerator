`timescale 1ns/1ps
module fabric_tb;
    localparam INPUT_CMD = 32'h009f7c01, CONV_CMD = 32'h03c20a50;

    // 클럭과 리셋
    reg aclk = 0, aresetn = 0;

    // AXI-Lite 쓰기
    reg  [12:0] s_axi_awaddr;
    reg  [2:0]  s_axi_awprot = 0;
    reg         s_axi_awvalid = 0;
    wire        s_axi_awready;
    reg  [31:0] s_axi_wdata;
    reg  [3:0]  s_axi_wstrb;
    reg         s_axi_wvalid = 0;
    wire        s_axi_wready;
    wire [1:0]  s_axi_bresp;
    wire        s_axi_bvalid;
    reg         s_axi_bready = 0;

    // AXI-Lite 읽기
    reg  [12:0] s_axi_araddr;
    reg  [2:0]  s_axi_arprot = 0;
    reg         s_axi_arvalid = 0;
    wire        s_axi_arready;
    wire [31:0] s_axi_rdata;
    wire [1:0]  s_axi_rresp;
    wire        s_axi_rvalid;
    reg         s_axi_rready = 0;

    // DMA 스트림
    reg  [15:0] s_axis_tdata = 16'h9876;
    reg  [1:0]  s_axis_tkeep = 3;
    reg         s_axis_tlast = 0, s_axis_tvalid = 0;
    wire        s_axis_tready;
    wire [15:0] m_axis_tdata;
    wire [1:0]  m_axis_tkeep;
    wire        m_axis_tlast, m_axis_tvalid;
    reg         m_axis_tready = 0;

    // FB 쓰기 관측
    int         failures = 0;
    int         check_words = 0;
    int         expected_word = 0;
    int         observed_words = 0;
    wire [13:0] expected_addr;
    wire        fb_write;

    // 쓰기 순서는 채널 우선, 실제 BRAM 주소는 HWC 순서다.
    assign expected_addr = {observed_words[9:0], observed_words[13:10]};
    assign fb_write      = dut.accel.u_top_bottleneck.fmem_wr_en && !dut.accel.u_top_bottleneck.fmem_wr_dma;

    fabric dut (.*);

    // 입력은 하강 에지에 바꾸고 수락은 상승 에지에서 확인한다.
    always #5 aclk = ~aclk;

    always @(posedge aclk) if (check_words && fb_write) begin
        if (dut.accel.u_top_bottleneck.fmem_wr_addr !== expected_addr ||
                dut.accel.u_top_bottleneck.fmem_wr_data !== expected_word[15:0])
            $fatal(1,"FB mismatch word=%0d addr=%0d data=%h expected=%0d", observed_words, dut.accel.u_top_bottleneck.fmem_wr_addr, dut.accel.u_top_bottleneck.fmem_wr_data, expected_word);
        observed_words++;
    end

    task write_reg(input int a, d, s, resp);
        // TB가 WVALID를 AWVALID보다 두 클럭 먼저 올린다. 주소와 데이터가 각각 수락될 때까지 WDATA를 바꾸지 않는다.
        @(negedge aclk); s_axi_wdata = d; s_axi_wstrb = s; s_axi_wvalid = 1; // data before address
        repeat (2) @(negedge aclk); s_axi_awaddr = a; s_axi_awvalid = 1; do @(posedge aclk); while (!s_axi_awready);
        @(negedge aclk); s_axi_awvalid = 0; do @(posedge aclk); while (!s_axi_wready);
        // BREADY를 3클럭 늦춘 동안 BVALID와 기대 BRESP가 매번 유지되어야 한다. 0은 OKAY, 2는 SLVERR다.
        @(negedge aclk); s_axi_wvalid = 0; repeat (3) begin @(posedge aclk); if (!s_axi_bvalid || s_axi_bresp !== resp[1:0]) $fatal(1,"BRESP %h", a); end
        @(negedge aclk); s_axi_bready = 1; @(negedge aclk); s_axi_bready = 0;
    endtask
    task read_reg(input int a, resp, d, mask);
        @(negedge aclk); s_axi_araddr = a; s_axi_arvalid = 1; do @(posedge aclk); while (!s_axi_arready);
        // RREADY도 3클럭 늦춘다. 응답과 마스크로 고른 비트가 그동안 한 번이라도 기대값과 다르면 실패다.
        @(negedge aclk); s_axi_arvalid = 0; repeat (3) begin @(posedge aclk); if (!s_axi_rvalid || s_axi_rresp !== resp[1:0] || (s_axi_rdata & mask) !== d) $fatal(1,"read %h got %h resp %d", a, s_axi_rdata, s_axi_rresp); end
        @(negedge aclk); s_axi_rready = 1; @(negedge aclk); s_axi_rready = 0;
    endtask

    task send_packet(input int words, input int pattern = 0);
        for (int i = 0;i<words;i++) begin
            @(negedge aclk);
            // 첫 합성곱은 bias=1.0, 다음 합성곱은 정중앙의 같은 채널만 0.5로 곱한다(Q5.10).
            case (pattern)
                1: s_axis_tdata = 16'd1024;
                2: s_axis_tdata = ((i % 144) == (4 + 9*(i / 144))) ? 16'd512 : 0;
                default: s_axis_tdata = 0;
            endcase
            s_axis_tvalid = 1; s_axis_tlast = (i == words-1);
            // 수신 READY가 1인 상승 에지까지 같은 0 워드를 유지한다. 마지막 인덱스에서만 TLAST를 붙인다.
            do @(posedge aclk); while (s_axis_tready !== 1);
        end
        @(negedge aclk); s_axis_tvalid = 0; s_axis_tlast = 0;
    endtask

    task wait_done(input int cmd);
        bit done;
        // 다음 층의 명령은 실제 버스 읽기에서 현재 층의 DONE을 확인한 뒤에만 보낸다.
        do begin
            @(negedge aclk); s_axi_araddr = 0; s_axi_arvalid = 1;
            do @(posedge aclk); while (!s_axi_arready);
            @(negedge aclk); s_axi_arvalid = 0; s_axi_rready = 1;
            // 읽기 응답이 OKAY이고 오류 비트 [31]이 0이며, 하위 28비트가 방금 쓴 명령인지 먼저 확인한다.
            @(posedge aclk); if (s_axi_rvalid !== 1 || s_axi_rresp !== 0 || s_axi_rdata[31] !== 0 || s_axi_rdata[27:0] !== cmd[27:0])
                $fatal(1,"command %h status %h", cmd, s_axi_rdata);
            // 상위 네 비트가 1일 때만 DONE이다. 정상 진행 상태라면 주소부터 다시 읽는다.
            done = (s_axi_rdata[31:28] === 4'h1);
            @(negedge aclk); s_axi_rready = 0;
        end while (!done);
    endtask

    task start_conv_and_read;
        @(negedge aclk); s_axi_awaddr = 0; s_axi_awvalid = 1; do @(posedge aclk); while (!s_axi_awready);
        @(negedge aclk); s_axi_awvalid = 0; s_axi_wdata = CONV_CMD; s_axi_wstrb = 15; s_axi_wvalid = 1;
        do @(posedge aclk); while (!s_axi_wready);
        // 쓰기 응답 수락과 같은 에지에 읽어야 컨트롤러의 이전 DONE이 남는 한 클럭을 검사할 수 있다.
        @(negedge aclk); s_axi_wvalid = 0; s_axi_bready = 1; s_axi_arvalid = 1; s_axi_araddr = 0;
        // 1100은 같은 상승 에지에 BVALID=1, ARREADY=1, BRESP=00이라는 뜻이다. TB는 BREADY와 ARVALID를 이미 올렸다.
        @(posedge aclk); if ({s_axi_bvalid, s_axi_arready, s_axi_bresp} !== 4'b1100) $fatal(1,"B/AR did not coincide");
        @(negedge aclk); s_axi_bready = 0; s_axi_arvalid = 0;
        repeat (3) begin
            // RREADY를 내린 3클럭 모두 새 합성곱 명령이어야 한다. 앞의 DONE 비트가 남으면 새 명령에 이전 DONE이 섞인 것이다.
            @(posedge aclk); if (s_axi_rvalid !== 1 || s_axi_rresp !== 0 || s_axi_rdata !== CONV_CMD) begin
                $display("FAIL B/AR snapshot: got %h expected %h", s_axi_rdata, CONV_CMD); failures++;
            end
        end
        @(negedge aclk); s_axi_rready = 1; @(negedge aclk); s_axi_rready = 0;
    endtask

    initial begin
        repeat (5) @(negedge aclk); aresetn = 1;
        read_reg('h1000, 0, 0, -1); write_reg(0, 'h000005a5, 15, 0); read_reg(0, 0, 'h5a5, 'hfffffff);
        // CMD 한 바이트 쓰기는 SLVERR이고 기존 0x5a5가 남아야 한다. 미지정 오프셋 4는 읽기와 쓰기 모두 오류다.
        write_reg(0, 'hfff, 1, 2); read_reg(0, 0, 'h5a5, 'hfffffff); write_reg(4, 9, 15, 2); read_reg(4, 2, 0, -1);
        for (int i = 0;i<3;i++) begin
            write_reg('h1000, i, 15, 0); read_reg('h1000, 0, i, -1);
            // TB가 내부 READY 셋을 강제로 내려 정체시킨다. 선택한 VALID 하나만 서고 DMA 쪽 READY는 0이어야 한다.
            @(negedge aclk); force dut.ready = 0; s_axis_tvalid = 1; #1; if (dut.v !== (3'b1<<i) || s_axis_tready !== 0) $fatal;
            // 대기 중인 VALID만으로도 ROUTE 쓰기는 실패해야 한다. 이어 READY=111로 풀어 TLAST 없는 첫 워드를 받게 한다.
            write_reg('h1000, 0, 15, 2); force dut.ready = 7; @(posedge aclk); @(negedge aclk); s_axis_tvalid = 0;
            // 첫 워드 뒤 VALID가 잠시 0이어도 패킷 잠금은 남는다. ROUTE 오류를 확인한 뒤 TLAST 워드를 넘겨 잠금을 푼다.
            write_reg('h1000, 0, 15, 2); @(negedge aclk); s_axis_tvalid = 1; s_axis_tlast = 1; @(posedge aclk); @(negedge aclk); s_axis_tvalid = 0; s_axis_tlast = 0;
        end
        // 경로 3과 부분 마스크 0011은 오류, 마스크 0000은 OKAY다. 세 경우 모두 마지막 경로 2가 보존돼야 한다.
        write_reg('h1000, 3, 15, 2); write_reg('h1000, 1, 3, 2); write_reg('h1000, 1, 0, 0); read_reg('h1000, 0, 2, -1);
        // 16비트 중 한 바이트만 유효하면(TKEEP=01) 입력 READY와 세 VALID 모두 0이어야 한다.
        s_axis_tvalid = 1; s_axis_tkeep = 1; #1; if (s_axis_tready || dut.v != 0) $fatal;
        // 앞의 라우팅 단위 검사에서 강제한 ready를 풀어 아래 두 번의 실행은 실제 DMA 핸드셰이크만 사용한다.
        release dut.ready; @(negedge aclk); s_axis_tvalid = 0; s_axis_tkeep = 3; aresetn = 0;
        repeat (4) @(negedge aclk); aresetn = 1; repeat (3) @(negedge aclk);
        // 실제 INPUT(32×32 RGB) 뒤 첫 3×3 합성곱을 보낸다. 직전 DONE이 새 CMD 읽기와 섞이지 않아야 한다.
        write_reg(0, INPUT_CMD, 15, 0); send_packet(3072); wait_done(INPUT_CMD);
        observed_words = 0; expected_word = 1024; check_words = 1;
        start_conv_and_read();
        write_reg('h1000, 1, 15, 0); send_packet(432);
        write_reg('h1000, 2, 15, 0); send_packet(16, 1);
        wait_done(CONV_CMD);
        if (observed_words != 16384) $fatal(1,"stem wrote %0d words", observed_words);
        // 표의 다음 명령은 SKIP이지만 의도적으로 같은 CONV를 바로 보낸다. 이번 Cin은 3이 아니라 16이다.
        observed_words = 0; expected_word = 512;
        write_reg(0, CONV_CMD, 15, 0);
        write_reg('h1000, 1, 15, 0); send_packet(2304, 2);
        write_reg('h1000, 2, 15, 0); send_packet(16);
        wait_done(CONV_CMD); check_words = 0;
        if (observed_words != 16384) $fatal(1,"off-schedule CONV wrote %0d words", observed_words);
        $display("PASS OFF_SCHEDULE: identical CMD=%h; full unforced RUN, 432 then 2304 kernel words; 16384 FB writes of 1024 then 16384 of 512", CONV_CMD);
        // 이미지 완료 전 리셋해도 다음 INPUT을 FB0으로 다시 받아야 한다.
        @(negedge aclk); aresetn = 0; repeat (4) @(negedge aclk); aresetn = 1;
        repeat (4) @(posedge aclk); read_reg(0, 0, 0, -1); read_reg('h1000, 0, 0, -1);
        write_reg(0, INPUT_CMD, 15, 0); send_packet(3072); wait_done(INPUT_CMD);
        if (failures) $fatal(1,"%0d directed checks failed", failures);
        $display("PASS fabric R82: decode / strobes / routing / simultaneous B+AR after ResNet INPUT / same CMD twice with checked MAC data / new INPUT after reset"); $finish;
    end
    // 32×32×16×27 탭과 버스 트래픽이 정상 종료할 시간을 주되, 교착은 실패로 끝낸다.
    initial begin #40000000; $fatal(1,"test timed out"); end
endmodule
