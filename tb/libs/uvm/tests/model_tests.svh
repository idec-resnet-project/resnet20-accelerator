    // --------------------------------
    // Full inference
    // --------------------------------
    class model_inference_test extends uvm_test;
        `uvm_component_utils(model_inference_test)

        bottleneck_env env;
        model_run_config cfg;
        model_run_seq seq;
        function new(string name, uvm_component parent);
            super.new(name, parent);
            uvm_top.set_report_severity_id_action(UVM_INFO, "RNTST", UVM_NO_ACTION);
            uvm_top.set_report_severity_id_action(UVM_INFO, "UVM/COMP/NAMECHECK", UVM_NO_ACTION);
            uvm_top.set_report_severity_id_action(UVM_INFO, "TEST_DONE", UVM_NO_ACTION);
            uvm_top.set_report_severity_id_action(UVM_INFO, "UVM/REPORT/SERVER", UVM_NO_ACTION);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(model_run_config)::get(this, "", "run_cfg", cfg))
                test_fatal("NOCFG", "Missing model_run_config");
            env = bottleneck_env::type_id::create("env", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            env.scoreboard.cfg = cfg;
            seq = new;
            seq.env = env;
            seq.cfg = cfg;
        endfunction

        task reset_dut();
            @(negedge env.ctrl.driver.vif.clk);
            env.ctrl.driver.vif.reset_request = 1;
            repeat (4) @(posedge env.ctrl.driver.vif.clk);
`ifdef TB_CORE_POST_SYNTHESIS
            // Xilinx primitives remain under global startup reset for 100 ns.
            // 합성 후 시험에서만 프리미티브의 전역 리셋 시간이 지날 때까지 기다린다.
            #100ns;
`endif
            @(negedge env.ctrl.driver.vif.clk);
            env.ctrl.driver.vif.reset_request = 0;
        endtask

        task check_reset();
            bit [31:0] state;
            seq.read_status(state);
            if (state != 0) test_fatal("RESET", $sformatf("Unexpected status %08h", state));
        endtask

        task run_inference();
            reset_dut();
            check_reset();
            seq.start(null);
            // 결과값이 맞아도 VALID가 READY를 기다린 클럭이 하나도 없으면 출력 대기를 시험하지 못한 것이다.
            if (env.streams[RESULT].monitor.stall_cycles == 0)
                test_fatal("NO_STALL", "Inference did not exercise result backpressure");
            // seq가 PERF를 출력한 뒤에 마지막 TLAST 뒤의 추가 전송을 검사한다. 이 8클럭은 추론 시간에서 빠진다.
            env.streams[RESULT].driver.check_result_drain();
        endtask

        task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            run_inference();
            phase.drop_objection(this);
        endtask
        function void final_phase(uvm_phase phase);
            uvm_report_server server;
            int status_file;
            super.final_phase(phase);
            server = uvm_report_server::get_server();
            if (cfg.commands.size() == 0 || env.scoreboard.checked_commands != cfg.commands.size())
                test_error("COMMAND_COUNT", "The command plan did not complete");
            // 모든 명령이 채점되고 자체 오류와 UVM 오류가 모두 없을 때만 실행 스크립트용 통과 파일을 남긴다.
            if (!test_failed && server.get_severity_count(UVM_ERROR) == 0 &&
                server.get_severity_count(UVM_FATAL) == 0) begin
                status_file = $fopen("uvm_test_passed", "w");
                if (status_file)
                    $fclose(status_file);
                else
                    test_error("STATUS_FILE", "Cannot create uvm_test_passed");
            end
        endfunction
    endclass
