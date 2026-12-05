    // --------------------------------
    // Stream packet
    // --------------------------------
    class axis_item extends uvm_sequence_item;
        `uvm_object_utils(axis_item)

        model_words_t words;
        // 송신은 words에서 count개를 꺼내고, 수신은 count개를 기다린다. 실제 수신값은 이 배열이 아니라 모니터가 수집한다.
        int count;
        int initial_delay = 0;
        int gap_max = 0;
        int timeout_cycles = 1_000_000;
        bit armed, aborted, timed_out;
        function new(string name = "axis_item");
            super.new(name);
        endfunction
    endclass

    // --------------------------------
    // Single packet sequence
    // --------------------------------
    class axis_transfer extends uvm_sequence #(axis_item);
        axis_item request;
        function new(string name = "axis_transfer");
            super.new(name);
        endfunction

        virtual task body();
            start_item(request);
            // request 한 건은 한 워드가 아니라 패킷 하나다. 드라이버가 끝내야 시퀀스가 중단·시간 초과 여부를 읽는다.
            finish_item(request);
        endtask
    endclass

    // --------------------------------
    // Source and sink driver
    // --------------------------------
    class axis_driver extends uvm_driver #(axis_item);
        `uvm_component_utils(axis_driver)

        virtual axis_if vif;
        bit sink;
        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            // 어느 스트림 핀을 구동할지는 에이전트 이름에 맞춰 top이 등록한 vif로 정한다.
            if (!uvm_config_db#(virtual axis_if)::get(this, "", "vif", vif))
                test_fatal("NOVIF", "Missing AXI-Stream interface");
        endfunction

        task drive(axis_item item);
            int beat, gap, stall;
            bit accepted, final_beat;
            beat = 0;
            stall = 0;
            gap = item.initial_delay;
            // The model sequence waits here before issuing an output command.
            // armed는 수신 루프가 시작됐다는 표시다. 초기 지연이 남아 있으면 TREADY는 아직 0이다.
            item.armed = 1;
            while (beat < item.count) begin
                // 패킷 중간에 리셋을 보면 남은 워드를 보내거나 받지 않고 aborted로 돌려준다. 대기 시간 초과와 구분한다.
                if (!vif.nrst) begin
                    item.aborted = 1;
                    break;
                end
                final_beat = beat == item.count - 1;
                if (sink) begin
                    // Leave the final beat pending until the DUT asserts TLAST.
                    // 마지막 예상 워드에서는 TLAST가 확실히 1일 때만 받는다. TLAST가 빠지면 전송 제한 시간에 걸린다.
                    vif.tready = gap == 0 && (!final_beat || vif.tlast === 1'b1);
                end else begin
                    // 송신 간격에는 TVALID를 내린다. 간격이 끝난 뒤 DUT가 TREADY를 늦추면 같은 beat의 데이터와 TLAST를 계속 제시한다.
                    vif.tvalid = gap == 0;
                    vif.tdata = item.words[beat][15:0];
                    vif.tlast = final_beat;
                end
                @(posedge vif.clk);
                // 상승 에지에서 수락 여부를 정하고, 다음 하강 에지에 워드 번호를 넘긴다. 기다리는 동안에는 같은 워드다.
                accepted = vif.nrst && vif.tvalid && vif.tready &&
                           (!sink || !final_beat || vif.tlast === 1'b1);
                @(negedge vif.clk);
                if (accepted) begin
                    beat++;
                    // 한 워드가 수락되면 대기 횟수를 지운다. 다음 워드 앞에 넣을 빈 클럭 수도 이때 새로 고른다.
                    stall = 0;
                    gap = item.gap_max ? $urandom_range(item.gap_max, 0) : 0;
                // TB가 일부러 넣은 gap은 timeout에 세지 않는다. gap이 끝난 뒤에도 수락되지 않은 연속 클럭만 stall에 더한다.
                end else if (gap > 0) gap--;
                else if (++stall >= item.timeout_cycles) begin
                    // 송신은 READY, 수신은 VALID나 마지막 TLAST가 끝내 오지 않은 경우다. 호출한 시퀀스가 timed_out을 보고 실패 처리한다.
                    item.timed_out = 1;
                    break;
                end
            end
            // 정상 종료·리셋·시간 초과 모두 수신은 READY, 송신은 VALID를 내려 같은 워드가 한 번 더 넘어가지 않게 한다.
            if (sink) vif.tready = 0;
            else vif.tvalid = 0;
        endtask

        // 채점과 지연 측정이 끝난 뒤에만 READY를 연다. 마지막 TLAST 뒤에 대기 중인 워드도 실제 전송으로 잡는다.
        task check_result_drain();
            localparam int DRAIN_CYCLES = 8;
            int extra = 0;
            @(negedge vif.clk);
            vif.tready = 1;
            repeat (DRAIN_CYCLES) begin
                @(posedge vif.clk);
                // 이 8클럭은 READY가 계속 1이다. VALID가 1이면 추가 전송이고, X/Z여도 정상 종료로 보지 않는다.
                if (vif.tvalid === 1'b1) extra++;
                else if (vif.tvalid !== 1'b0) test_error("RESULT_DRAIN", "Unknown TVALID after final TLAST");
            end
            @(negedge vif.clk);
            vif.tready = 0;
            $display("[PERF_DRAIN] ready_cycles=%0d extra_words=%0d", DRAIN_CYCLES, extra);
            if (extra) test_error("EXTRA_BEAT", "Result transfer after final TLAST");
        endtask

        task run_phase(uvm_phase phase);
            axis_item item;
            if (sink) vif.tready = 0;
            else begin
                vif.tvalid = 0;
                vif.tlast = 0;
                vif.tdata = 0;
            end
            forever begin
                seq_item_port.get_next_item(item);
                wait (vif.nrst);
                // 첫 신호는 리셋 해제 뒤 하강 에지에 구동한다. 드라이버와 모니터는 다음 상승 에지에서 같은 전송을 본다.
                @(negedge vif.clk);
                drive(item);
                seq_item_port.item_done();
            end
        endtask
    endclass

    // --------------------------------
    // Observed transfer
    // --------------------------------
    class axis_beat extends uvm_object;
        model_stream_e stream;
        logic [15:0] data;
        logic [1:0] keep;
        logic last;
        function new(string name = "axis_beat");
            super.new(name);
        endfunction
    endclass

    // --------------------------------
    // Handshake and stall monitor
    // --------------------------------
    class axis_monitor extends uvm_monitor;
        `uvm_component_utils(axis_monitor)

        virtual axis_if vif;
        model_stream_e stream;
        uvm_analysis_port #(axis_beat) observed;
        int stall_cycles = 0;
        function new(string name, uvm_component parent);
            super.new(name, parent);
            observed = new("observed", this);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual axis_if)::get(this, "", "vif", vif))
                test_fatal("NOVIF", "Missing AXI-Stream monitor interface");
        endfunction

        task run_phase(uvm_phase phase);
            axis_beat beat;
            bit stalled;
            logic [18:0] held;
            forever begin
                @(posedge vif.clk);
                if (!vif.nrst) begin
                    // 리셋 전 미수락 워드를 해제 뒤 첫 워드와 비교하지 않도록 직전 stall 표시를 지운다.
                    stalled = 0;
                    continue;
                end
                // A pending transfer must keep its payload and TVALID stable.
                // 직전 클럭에서 VALID만 1이었다면 수락되는 클럭까지 VALID와 데이터·KEEP·LAST를 그대로 유지해야 한다.
                if (stalled && (vif.tvalid !== 1'b1 ||
                    {vif.tdata, vif.tkeep, vif.tlast} !== held))
                    test_error("AXIS_STALL", "TVALID or payload changed before handshake");
                // 모니터가 세는 stall은 핀에서 VALID=1, READY=0인 클럭이다. 드라이버가 상대 신호를 기다리는 timeout 횟수와 다르다.
                stalled = vif.tvalid && !vif.tready;
                if (stalled) begin
                    stall_cycles++;
                    held = {vif.tdata, vif.tkeep, vif.tlast};
                end
                // 상승 에지에서 양쪽이 모두 1일 때만 워드 하나를 채점기에 보낸다. 오래 대기한 같은 워드도 한 번만 센다.
                if (vif.tvalid && vif.tready) begin
                    beat = new;
                    beat.stream = stream;
                    beat.data = vif.tdata;
                    beat.keep = vif.tkeep;
                    beat.last = vif.tlast;
                    observed.write(beat);
                end
            end
        endtask
    endclass

    // --------------------------------
    // AXI-Stream agent
    // --------------------------------
    class axis_agent extends uvm_agent;
        `uvm_component_utils(axis_agent)

        uvm_sequencer #(axis_item) sequencer;
        axis_driver driver;
        axis_monitor monitor;
        model_stream_e stream;
        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            sequencer = new("sequencer", this);
            driver = axis_driver::type_id::create("driver", this);
            // RESULT에서만 TB가 READY를 구동한다. 나머지 세 포트는 TB가 데이터와 VALID를 보내는 쪽이다.
            driver.sink = stream == RESULT;
            monitor = axis_monitor::type_id::create("monitor", this);
            // 모니터가 각 워드에 포트 번호를 붙여야 채점기가 FEATURE·KERNEL·BIAS·RESULT의 길이와 TLAST를 따로 비교할 수 있다.
            monitor.stream = stream;
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass
