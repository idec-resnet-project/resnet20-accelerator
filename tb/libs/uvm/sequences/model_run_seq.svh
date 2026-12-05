    // --------------------------------
    // Model command sequence
    // --------------------------------
    // 모델의 명령 표를 차례로 실행한다. 레지스터 쓰기, 스트림 전송, DONE 확인, 채점이 명령 하나의 단위다.
    class model_run_seq extends uvm_sequence #(uvm_sequence_item);
        bottleneck_env env;
        model_run_config cfg;

        function new(string name = "model_run_seq");
            super.new(name);
        endfunction

        // --------------------------------
        // AXI-Lite command and status
        // --------------------------------
        task access_reg(bit write, bit [31:0] address, inout bit [31:0] data,
                        input int aw_delay = 0, input int w_delay = 0,
                        input bit [1:0] expected_resp = 0);
            axi_lite_transfer transfer = new;
            axi_lite_item item = new;
            item.write = write;
            item.addr = address;
            item.data = data;
            item.aw_delay = aw_delay;
            item.w_delay = w_delay;
            item.timeout_cycles = cfg.timeout_cycles;
            transfer.request = item;
            transfer.start(env.ctrl.sequencer);
            if (item.resp !== expected_resp)
                test_fatal("AXI_RESP", $sformatf("Response %0h for address %08h", item.resp, address));
            data = item.data;
        endtask

        task write_command(model_command cmd, int aw_delay = 0, int w_delay = 0);
            bit [31:0] word_value;
            word_value = cmd.instruction;
            access_reg(1, cfg.command_addr, word_value, aw_delay, w_delay);
        endtask

        task read_status(output bit [31:0] state);
            state = 0;
            access_reg(0, cfg.status_addr, state);
        endtask

        task wait_status(output bit [31:0] state, output bit timed_out);
            int max_polls;
            // Budget four cycles for an AXI-Lite read plus the idle polling gap.
            // 제한은 읽기 횟수가 아니라 클럭 수다. 읽기 1회에 4클럭과 다음 조회까지의 대기 시간을 잡는다.
            max_polls = cfg.timeout_cycles / (4 + cfg.status_poll_gap_cycles);
            timed_out = 0;
            for (int i = 0; i < max_polls; i++) begin
                if (i > 0)
                    repeat (cfg.status_poll_gap_cycles) @(posedge env.ctrl.driver.vif.clk);
                read_status(state);
                if (state & (cfg.error_mask | cfg.done_mask)) return;
            end
            timed_out = 1;
        endtask

        // --------------------------------
        // AXI-Stream transfers
        // --------------------------------
        function axis_item source_request(model_command cmd, model_stream_e stream);
            axis_item item = new;
            item.words = cmd.payload[stream].words;
            item.count = item.words.size();
            item.timeout_cycles = cfg.timeout_cycles;
            // 포트마다 첫 워드 시점을 어긋나게 하고 전송 사이에도 빈 클럭을 넣어 세 포트가 동시에 준비된다고 가정하지 않는다.
            item.initial_delay = int'(stream) * 2;
            item.gap_max = stream == BIAS ? 3 : 1;
            return item;
        endfunction

        task transfer_stream(model_stream_e stream, axis_item item);
            axis_transfer transfer = new;
            transfer.request = item;
            transfer.start(env.streams[stream].sequencer);
        endtask

        task send_source(model_command cmd, model_stream_e stream);
            axis_item item;
            if (cmd.payload[stream].words.size() == 0) return;
            item = source_request(cmd, stream);
            transfer_stream(stream, item);
            if (item.timed_out || item.aborted)
                test_fatal("TX_FAILED", $sformatf("%s transfer did not finish", stream.name()));
        endtask

        // --------------------------------
        // Command execution
        // --------------------------------
        task send_and_check(model_command cmd, int index);
            bit [31:0] state;
            bit timed_out;
            env.scoreboard.begin_command(cmd);
            // 짝수 명령은 주소가, 홀수 명령은 데이터가 먼저 나가도록 AW와 W의 지연을 번갈아 준다.
            write_command(cmd, (index % 2) * 2, (1 - index % 2) * 2);
            if (index == 0) begin
                read_status(state);
                // 첫 INPUT의 데이터를 보내기 전이므로 아직 DONE이나 ERROR가 보이면 이전 상태가 남은 것이다.
                if (state & (cfg.done_mask | cfg.error_mask))
                    test_fatal("STALE_STATUS", "New INPUT retained old status before receiving data");
            end
            // 이 시험은 가속기의 입력 포트 세 개를 독립 구동한다. 보드의 송신 DMA 하나와 ROUTE 전환은 여기서 재현하지 않는다.
            // The feature, kernel, and bias DMA channels are independent.
            fork
                send_source(cmd, FEATURE);
                send_source(cmd, KERNEL);
                send_source(cmd, BIAS);
            join
            wait_status(state, timed_out);
            if (timed_out || (state & cfg.error_mask) || !(state & cfg.done_mask))
                test_fatal("COMMAND_FAILED", $sformatf("command[%0d] state=%08h timeout=%0b",
                                                       index, state, timed_out));
        endtask

        task execute_command(model_command cmd, int index);
            axis_item receive_item;
            // 결과가 있는 명령은 수신기가 준비됐다는 신호를 기다린 뒤 명령을 보낸다. 출력 쪽 대기도 시험에 포함된다.
            if (cmd.result_count != 0) begin
                receive_item = new;
                receive_item.count = cmd.result_count;
                receive_item.timeout_cycles = cfg.timeout_cycles;
                receive_item.initial_delay = 100;
                receive_item.gap_max = 3;
                // Arm the output sink before the command can produce data.
                fork
                    transfer_stream(RESULT, receive_item);
                    begin
                        // 수신 시작을 기다리는 것이지 READY가 1이 되길 기다리는 것은 아니다. READY 지연과 명령 실행이 겹칠 수 있다.
                        wait (receive_item.armed);
                        send_and_check(cmd, index);
                    end
                join
                if (receive_item.timed_out || receive_item.aborted)
                    test_fatal("RX_FAILED", "Result transfer did not finish");
            end else begin
                send_and_check(cmd, index);
            end
            // 출력 명령은 수신과 상태 조회가 모두 끝난 뒤에 채점한다. DONE만으로 로짓 수신을 대신하지 않는다.
            env.scoreboard.end_command();
        endtask

        // PERF는 첫 명령을 시작한 때부터 마지막 채점이 끝날 때까지의 시뮬레이션 클럭이다. 리셋과 실제 PS 실행 시간은 포함하지 않는다.
        virtual task body();
            time start_ns, cmd_ns;
            start_ns = $time;
            foreach (cfg.commands[i]) begin
                cmd_ns = $time;
                execute_command(cfg.commands[i], i);
                $display("[PERF_CMD] index=%0d word=%08h cycles=%0d f/k/b/out=%0d/%0d/%0d/%0d", i,
                    cfg.commands[i].instruction, ($time - cmd_ns) / cfg.clock_period_ns,
                    env.scoreboard.count[0],env.scoreboard.count[1],env.scoreboard.count[2],env.scoreboard.count[3]);
                $fflush();
            end
            $display("[PERF] commands=%0d cycles=%0d clock_ns=%0d f/k/b/out=%0d/%0d/%0d/%0d output_stalls=%0d snr=%s",
                env.scoreboard.checked_commands, ($time - start_ns) / cfg.clock_period_ns, cfg.clock_period_ns,
                env.scoreboard.total[0],env.scoreboard.total[1],env.scoreboard.total[2],env.scoreboard.total[3],
                env.streams[RESULT].monitor.stall_cycles,env.scoreboard.last_snr);
        endtask
    endclass
