    // --------------------------------
    // Register transaction
    // --------------------------------
    class axi_lite_item extends uvm_sequence_item;
        `uvm_object_utils(axi_lite_item)

        bit write;
        bit [31:0] addr, data;
        bit [1:0] resp;
        // 시퀀스가 명령마다 주소와 데이터의 지연을 따로 지정한다. timeout_cycles는 지연 뒤 각 채널에서 기다릴 한도다.
        int aw_delay, w_delay;
        int timeout_cycles = 1_000_000;
        function new(string name = "axi_lite_item");
            super.new(name);
        endfunction
    endclass

    // --------------------------------
    // Single register access
    // --------------------------------
    class axi_lite_transfer extends uvm_sequence #(axi_lite_item);
        axi_lite_item request;
        function new(string name = "axi_lite_transfer");
            super.new(name);
        endfunction

        virtual task body();
            start_item(request);
            // access_reg에서 채운 request를 넘긴다. 드라이버가 item_done을 호출해야 호출 측이 같은 객체의 응답을 읽는다.
            finish_item(request);
        endtask
    endclass

    // --------------------------------
    // AXI-Lite channel driver
    // --------------------------------
    class axi_lite_driver extends uvm_driver #(axi_lite_item);
        `uvm_component_utils(axi_lite_driver)

        virtual axi_lite_if vif;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            // top이 등록한 ctrl 인터페이스를 이름으로 찾는다. 경로가 다르면 명령을 구동할 핀이 없으므로 여기서 중단한다.
            if (!uvm_config_db#(virtual axi_lite_if)::get(this, "", "vif", vif))
                test_fatal("NOVIF", "Missing AXI-Lite interface");
        endfunction

        task drive_aw(axi_lite_item item);
            repeat (item.aw_delay) @(negedge vif.clk);
            vif.awaddr = item.addr;
            vif.awvalid = 1;
            for (int i = 0; i < item.timeout_cycles; i++) begin
                // 하강 에지에 구동한 주소가 다음 상승 에지에서 수락됐는지 본 뒤 AWVALID를 내린다.
                @(posedge vif.clk);
                // AWVALID가 이미 1이므로 AWREADY만 보면 된다. nrst가 0이면 수락을 기다리지 않고 주소를 거둔다.
                if (!vif.nrst || vif.awready) begin
                    @(negedge vif.clk);
                    vif.awvalid = 0;
                    return;
                end
            end
            // 주소를 제시한 뒤 한도 내에 AWREADY를 못 봤다. W가 먼저 수락됐어도 AW 성공으로 치지 않는다.
            test_fatal("AXI_TIMEOUT", "AW timeout");
        endtask

        task drive_w(axi_lite_item item);
            repeat (item.w_delay) @(negedge vif.clk);
            vif.wdata = item.data;
            vif.wvalid = 1;
            for (int i = 0; i < item.timeout_cycles; i++) begin
                @(posedge vif.clk);
                // WVALID가 1인 채 WREADY를 기다리므로 데이터는 고정된다. 수락되거나 리셋되면 다음 하강 에지에 WVALID를 내린다.
                if (!vif.nrst || vif.wready) begin
                    @(negedge vif.clk);
                    vif.wvalid = 0;
                    return;
                end
            end
            // WREADY를 끝내 받지 못한 경우다. 주소 채널 제한과 별도로 어느 쪽에서 막혔는지 보고한다.
            test_fatal("AXI_TIMEOUT", "W timeout");
        endtask

        task drive_write(axi_lite_item item);
            // AW and W can arrive in either order.
            // 주소와 데이터를 따로 구동해 AW가 먼저 오거나 W가 먼저 오는 경우를 모두 시험한다.
            fork
                drive_aw(item);
                drive_w(item);
            join
            // 정상 쓰기에서는 AW와 W가 모두 수락된 뒤에만 BREADY를 올린다. 주소나 데이터 수락만으로는 응답이 끝난 게 아니다.
            vif.bready = 1;
            for (int i = 0; i < item.timeout_cycles; i++) begin
                @(posedge vif.clk);
                if (!vif.nrst || vif.bvalid) begin
                    // BREADY가 1인 상승 에지에서 BRESP를 기록한다. 리셋이면 버스 응답 대신 오류 코드 2'b10을 돌려준다.
                    item.resp = vif.nrst ? vif.bresp : 2'b10;
                    @(negedge vif.clk);
                    vif.bready = 0;
                    return;
                end
            end
            // AW·W를 보낸 뒤 BVALID를 받지 못한 경우다. 앞선 두 채널과 별도로 응답 대기 시간을 센다.
            test_fatal("AXI_TIMEOUT", "B timeout");
        endtask

        task drive_read(axi_lite_item item);
            bit accepted;
            // Once AR is accepted, wait only for the read response.
            accepted = 0;
            vif.araddr = item.addr;
            vif.arvalid = 1;
            // 주소를 내보낼 때부터 RREADY를 올린다. DUT가 일찍 응답해도 RVALID가 선 상승 에지에 데이터를 받을 수 있다.
            vif.rready = 1;
            for (int i = 0; i < item.timeout_cycles; i++) begin
                @(posedge vif.clk);
                if (vif.arready) accepted = 1;
                if (!vif.nrst || vif.rvalid) begin
                    item.data = vif.rdata;
                    // 읽기 데이터와 응답을 같은 요청 객체에 담는다. 리셋 중에 읽은 값은 정상 응답으로 돌려주지 않는다.
                    item.resp = vif.nrst ? vif.rresp : 2'b10;
                    @(negedge vif.clk);
                    vif.arvalid = 0;
                    vif.rready = 0;
                    return;
                end
                @(negedge vif.clk);
                // 주소가 한 번 수락되면 ARVALID만 내린다. RREADY는 응답을 받을 때까지 유지해 읽기를 중복 요청하지 않는다.
                if (accepted) vif.arvalid = 0;
            end
            // 읽기는 쓰기와 달리 루프 하나가 AR 수락과 R 응답 대기를 함께 제한한다.
            test_fatal("AXI_TIMEOUT", "AR/R timeout");
        endtask

        task run_phase(uvm_phase phase);
            axi_lite_item item;
            vif.awvalid = 0;
            vif.awprot = 0;
            vif.wvalid = 0;
            // WSTRB 네 비트를 모두 켜므로 명령 레지스터의 네 바이트를 한 번에 쓴다.
            vif.wstrb = '1;
            vif.bready = 0;
            vif.arvalid = 0;
            vif.arprot = 0;
            vif.rready = 0;
            forever begin
                seq_item_port.get_next_item(item);
                // 요청을 받아도 리셋 중에는 버스를 구동하지 않는다. 해제 뒤 하강 에지에 시작해 DUT의 상승 에지 샘플링과 분리한다.
                wait (vif.nrst);
                @(negedge vif.clk);
                if (item.write) drive_write(item);
                else drive_read(item);
                // 레지스터 요청 한 건을 마쳤다는 UVM 통지다. 가속기가 계산을 끝냈다는 DONE 비트와 다르다.
                seq_item_port.item_done();
            end
        endtask
    endclass

    // --------------------------------
    // Completed write monitor
    // --------------------------------
    class axi_lite_monitor extends uvm_monitor;
        `uvm_component_utils(axi_lite_monitor)

        virtual axi_lite_if vif;
        uvm_analysis_port #(axi_lite_item) observed;
        function new(string name, uvm_component parent);
            super.new(name, parent);
            observed = new("observed", this);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual axi_lite_if)::get(this, "", "vif", vif))
                test_fatal("NOVIF", "Missing AXI-Lite monitor interface");
        endfunction

        task run_phase(uvm_phase phase);
            bit [31:0] awaddr, wdata;
            axi_lite_item item;
            forever begin
                @(posedge vif.clk);
                // 리셋 중의 핀 값으로는 쓰기를 세지 않는다. 아래 세 조건은 리셋 해제 후 같은 상승 에지에서 각각 검사한다.
                if (!vif.nrst) continue;
                // 두 채널이 수락된 값을 따로 기억했다가 B 응답이 수락될 때 쓰기 한 건으로 채점기에 보낸다.
                if (vif.awvalid && vif.awready) awaddr = vif.awaddr;
                if (vif.wvalid && vif.wready) wdata = vif.wdata;
                if (vif.bvalid && vif.bready) begin
                    item = new;
                    item.write = 1;
                    item.addr = awaddr;
                    item.data = wdata;
                    item.resp = vif.bresp;
                    // 채점기에는 요청 객체가 아니라 핀에서 복원한 쓰기 한 건을 보낸다. 상태 읽기 응답은 호출한 시퀀스가 확인한다.
                    observed.write(item);
                end
            end
        endtask
    endclass

    // --------------------------------
    // AXI-Lite agent
    // --------------------------------
    class axi_lite_agent extends uvm_agent;
        `uvm_component_utils(axi_lite_agent)

        uvm_sequencer #(axi_lite_item) sequencer;
        axi_lite_driver driver;
        axi_lite_monitor monitor;
        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            sequencer = new("sequencer", this);
            driver = axi_lite_driver::type_id::create("driver", this);
            monitor = axi_lite_monitor::type_id::create("monitor", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            // 이 연결은 시퀀스의 요청을 드라이버에 전달한다. 채점기에 가는 관측값은 모니터의 별도 포트를 지난다.
            driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass
