    `uvm_analysis_imp_decl(_axi)
    `uvm_analysis_imp_decl(_axis)

    // --------------------------------
    // Monitor-based checks
    // --------------------------------
    // 드라이버가 보내려던 값이 아니라 모니터가 실제로 관측한 명령과 전송 워드를 검사한다.
    class bottleneck_scoreboard extends uvm_scoreboard;
        `uvm_component_utils(bottleneck_scoreboard)

        uvm_analysis_imp_axi #(axi_lite_item, bottleneck_scoreboard) axi;
        uvm_analysis_imp_axis #(axis_beat, bottleneck_scoreboard) axis;
        model_run_config cfg;
        model_command current;
        // Per-command and cumulative handshake counts
        int count[4];
        int total[4];
        int writes;
        int checked_commands;
        model_words_t captured_logits;
        bit show_result_table = 1;
        string last_snr = "unavailable";

        function new(string name, uvm_component parent);
            super.new(name, parent);
            axi = new("axi", this);
            axis = new("axis", this);
            foreach (total[s]) total[s] = 0;
            checked_commands = 0;
        endfunction

        function void begin_command(model_command command);
            current = command;
            writes = 0;
            if (command.result_count != 0)
                captured_logits = new[command.result_count];
            // count는 명령이 바뀔 때마다 0으로 돌리지만 total은 추론 전체의 포트별 전송량으로 남긴다.
            foreach (count[s]) count[s] = 0;
        endfunction

        function int expected_count(int stream);
            if (stream == RESULT) return current.result_count;
            return current.payload[stream].words.size();
        endfunction

        // --------------------------------
        // Observed command and packet data
        // --------------------------------
        function void write_axi(axi_lite_item item);
            if (current == null) return;
            writes++;
            // 완료된 쓰기의 주소·명령값·응답을 확인한다. 상태 조회용 읽기는 이 쓰기 횟수에 들어오지 않는다.
            if (item.addr !== cfg.command_addr || item.data !== current.instruction ||
                item.resp !== 2'b00)
                test_error("COMMAND", "Observed AXI-Lite command mismatch");
        endfunction

        // 포트마다 수락된 워드 수를 따로 센다. 마지막 워드에서만 TLAST가 왔는지 보고, 입력은 데이터까지 대조한다.
        function void write_axis(axis_beat beat);
            int stream_index, index;
            if (current == null) return;
            stream_index = int'(beat.stream);
            index = count[stream_index];
            count[stream_index]++;
            total[stream_index]++;
            if (index >= expected_count(stream_index)) begin
                test_error("EXTRA_BEAT", $sformatf("%s beat %0d", beat.stream.name(), index));
                return;
            end
            if (beat.keep !== 2'b11 || beat.last !== (index == expected_count(stream_index) - 1))
                test_error("FRAMING", $sformatf("%s beat %0d", beat.stream.name(), index));
            if (stream_index == RESULT) begin
                check_result_word(index, beat.data);
            end else if (beat.data !== current.payload[stream_index].words[index][15:0])
                test_error("PAYLOAD", $sformatf("%s beat %0d", beat.stream.name(), index));
        endfunction

        // --------------------------------
        // Final logit SNR
        // --------------------------------
        function void check_result_word(int index, logic [15:0] data);
            if ($isunknown(data)) begin
                test_error("RESULT", $sformatf("Unknown data at logit %0d", index));
                return;
            end
            // 예를 들어 16'hFE00은 65024가 아니라 -512다. 부호를 먼저 확장해야 Q5.10으로 환산할 때 -0.5가 된다.
            captured_logits[index] = int'($signed(data));
        endfunction

        // 여기서는 실수 기준값과의 SNR을 검사한다. 정수 한 워드까지 같은지는 run-perf.ps1이 PERF_LOGIT 기록을 읽어 따로 확인한다.
        function void check_logit_snr();
            int fd;
            real output_scale, reference, dut_output, error_value, abs_error;
            real signal_power, error_power, snr_db;
            string extra, snr_text, snr_status;

            fd = $fopen(current.reference_logits_path, "r");
            if (!fd) begin
                test_error("LOGIT_SNR", $sformatf("Cannot open %s", current.reference_logits_path));
                return;
            end
            signal_power = 0.0;
            error_power = 0.0;
            output_scale = 2.0 ** AXI_FRAC_BITS;
            
            if (show_result_table) begin
                $display("----------------------------------------------------------------\n");
                $display("***********       RESULT         ************\n");
                $display("%5s | %16s | %16s | %16s", "Index", "Float Reference", "DUT Output", "Absolute Error");
            end
            foreach (captured_logits[i]) begin
                if ($fscanf(fd, "%f", reference) != 1) begin
                    $fclose(fd);
                    test_error("LOGIT_SNR", $sformatf("Missing or invalid float reference logit %0d", i));
                    return;
                end
                if (captured_logits.size() <= 10) $display("[PERF_LOGIT] index=%0d raw=%0d", i, captured_logits[i]);
                dut_output = $itor(captured_logits[i]) / output_scale;
                error_value = reference - dut_output;
                abs_error = (error_value < 0.0) ? -error_value : error_value;
                // 로짓마다 기준값의 제곱과 오차의 제곱을 각각 더한다. 클래스별 dB를 평균 내거나 정답 클래스를 세지 않는다.
                signal_power += reference * reference;
                error_power += error_value * error_value;
                if (show_result_table)
                    $display("%5d | %16.8g | %16.8g | %16.8g",
                             i, reference, dut_output, abs_error);
            end

            if ($fscanf(fd, "%s", extra) == 1) begin
                $fclose(fd);
                test_error("LOGIT_SNR", "Extra float reference logits");
                return;
            end
            $fclose(fd);

            snr_status = "PASS";
            if (signal_power <= 0.0) begin
                snr_text = "undefined";
                snr_status = "FAIL";
                test_error("LOGIT_SNR", "Float reference logits have no signal power");
            end else if (error_power == 0.0) begin
                snr_text = "inf dB";
            end else begin
                snr_db = 10.0 * $log10(signal_power / error_power);
                snr_text = $sformatf("%.2f dB", snr_db);
                // 기본 하한은 50 dB이고 같은 값도 통과한다. 정수 워드 하나하나가 일치한다는 뜻은 아니다.
                if (snr_db < cfg.min_logit_snr_db) begin
                    snr_status = "FAIL";
                    test_error("LOGIT_SNR", $sformatf("SNR %.2f dB is below %.2f dB",
                                                      snr_db, cfg.min_logit_snr_db));
                end
            end
            last_snr = snr_text;
            if (show_result_table) begin
                $display("");
                $display("SNR: %s | %s", snr_text, snr_status);
                $display("----------------------------------------------------------------\n");
            end

        endfunction

        // --------------------------------
        // Transfer count checks
        // --------------------------------
        // 명령 한 건에 쓰기가 한 번이며 네 포트의 워드 수가 모두 맞아야 한다. 최종 출력이 다 모이면 SNR을 계산한다.
        function void end_command();
            if (writes != 1) test_error("COMMAND_COUNT", $sformatf("Observed %0d writes", writes));
            foreach (count[s]) begin
                if (count[s] != expected_count(s))
                    test_error("BEAT_COUNT", $sformatf("Stream %0d got %0d expected %0d",
                                                      s, count[s], expected_count(s)));
            end
            if (current.result_count != 0 && count[RESULT] == current.result_count)
                check_logit_snr();
            checked_commands++;
            current = null;
        endfunction
    endclass
