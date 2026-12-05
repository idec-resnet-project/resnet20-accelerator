    // --------------------------------
    // Expected values and output order
    // --------------------------------
    word_t directed_expected[0:1];
    word_t actual[0:MAX_TENSOR_WORDS-1];
    int pending[0:MAX_TENSOR_WORDS-1];
    bit scheduled[0:MAX_TENSOR_WORDS-1];
    int queued, received, expected_count, compare_width, compare_channels;
    longint elapsed, deadline;
    bit comparing;
    bit check_directed;
    string compare_name;

    task automatic begin_compare(input string name, input int width, channels, count,
                                 input longint cycle_budget, input bit directed = 0);
        @(posedge clk);
        in_enable = 0;
        compare_name = name;
        compare_width = width;
        compare_channels = channels;
        expected_count = count;
        queued = 0;
        received = 0;
        elapsed = 0;
        deadline = cycle_budget;
        check_directed = directed;
        // 레이어마다 예약 표를 비운다. 앞 레이어와 같은 HWC 주소를 다시 쓰는 것은 중복이 아니다.
        for (int i = 0; i < count; i++) scheduled[i] = 0;
        comparing = 1;
    endtask

    task automatic queue_output(input int index);
        // 범위와 총수뿐 아니라 같은 주소의 두 번째 예약도 거른다. 한 자리를 두 번 채워 다른 출력 누락을 숨길 수 없다.
        if (index < 0 || index >= expected_count || queued >= expected_count || scheduled[index])
            $fatal(1, "%s: invalid or duplicate output index %0d", compare_name, index);
        scheduled[index] = 1;
        // pending은 결과값이 아니라 저장 주소의 FIFO다. 채널부터 도는 입력 순서를 HWC 메모리 순서로 되돌린다.
        pending[queued] = index;
        queued++;
    endtask

    // --------------------------------
    // Output sampling and diagnostics
    // --------------------------------
    always @(negedge clk) begin : observe_output
        int index, y, x, oc;
        if (nrst) begin
            if (comparing) begin
                elapsed++;
                if (elapsed > deadline)
                    $fatal(1, "%s: timeout after %0d cycles (%0d/%0d outputs)",
                           compare_name, elapsed, received, expected_count);
            end
            if (out_enable === 1'b1) begin
                // 아직 예약한 주소가 없거나 비교가 끝났는데 유효 출력이 뜨면, 값이 그럴듯해도 이른 출력 또는 여분 출력이다.
                if (!comparing || received >= queued)
                    $fatal(1, "%s: unexpected or early output at sample %0d", compare_name, received);
                // Scheduled indices map stream order to HWC tensor storage.
                index = pending[received];
                if ($isunknown(out_data))
                    $fatal(1, "%s: unknown data at output index %0d", compare_name, index);
                // 지정 벡터만 워드별 기대값과 대조한다. 일반 레이어에서는 출력값을 actual에 받아 다음 레이어에 넘긴다.
                if (check_directed && out_data !== directed_expected[index]) begin
                    oc = index % compare_channels;
                    x = (index / compare_channels) % compare_width;
                    y = index / (compare_width * compare_channels);
                    $fatal(1, "%s (y=%0d x=%0d oc=%0d): expected %0d, got %0d",
                           compare_name, y, x, oc, directed_expected[index], out_data);
                end
                actual[index] = out_data;
                received++;
            // 유효 신호의 X/Z도 실패다. 단순히 0으로 보면 불명확한 출력을 빈 클럭으로 넘겨 버린다.
            end else if (out_enable !== 1'b0) begin
                $fatal(1, "%s: unknown out_enable", compare_name);
            end
        end
    end

    task automatic finish_compare;
        // 마지막 입력 직후에는 파이프라인에 결과가 남는다. 입력을 끄고 여유 구간까지 여분 출력도 감시한다.
        repeat (CORE_PIPELINE_CYCLES + 1) begin
            @(negedge clk);
            in_enable = 0;
        end
        // 마지막 하강 에지에서 관측기가 received를 갱신한 뒤 개수를 읽도록 1 ps 늦춘다.
        #1ps; // Let the final negedge observer finish before checking its counters.
        if (received != expected_count || queued != expected_count)
            $fatal(1, "%s: received %0d, scheduled %0d, expected %0d",
                   compare_name, received, queued, expected_count);
        comparing = 0;
        // FLOW는 예약 수와 수신 수가 맞았다는 뜻이다. 각 중간 레이어의 값까지 독립 기준과 같다는 PASS는 아니다.
        if (check_directed) $display("[ PASS ] %s (%0d exact words)", compare_name, received);
        else $display("[ FLOW ] %s (%0d words, %0d cycles)", compare_name, received, elapsed);
    endtask

    // --------------------------------
    // Final logit SNR
    // --------------------------------
    function automatic word_t format_logit(input word_t value);
        int sample, divisor;

        sample = int'(value);
        // 출력 소수부를 줄일 때는 절댓값에 반 단위를 더한 뒤 부호를 복원한다. 같은 Q5.10이면 아래 시프트는 0이다.
        if (OUTPUT_FRAC_BITS < CORE_FRAC_BITS) begin
            divisor = 1 << (CORE_FRAC_BITS - OUTPUT_FRAC_BITS);
            if (sample < 0) sample = -((-sample + divisor / 2) / divisor);
            else sample = (sample + divisor / 2) / divisor;
        end else begin
            sample = sample <<< (OUTPUT_FRAC_BITS - CORE_FRAC_BITS);
        end

        if (sample > 32767) return 32767;
        if (sample < -32768) return -32768;
        return word_t'(sample);
    endfunction

    task automatic check_logit_snr;
        localparam real MIN_SNR_DB = 50.0;
        localparam real OUTPUT_SCALE = 2.0 ** OUTPUT_FRAC_BITS;
        int fd, sample;
        real reference, error_value, signal_power, error_power, snr_db;
        string extra;

        fd = $fopen({data_dir, "/reference_logits_float.txt"}, "r");
        if (!fd) $fatal(1, "Cannot open float reference logits");
        signal_power = 0.0;
        error_power = 0.0;
        for (int i = 0; i < logit_count; i++) begin
            if ($fscanf(fd, "%f", reference) != 1)
                $fatal(1, "Missing or invalid float reference logit %0d", i);
            sample = int'(feature[i]);
            // 정수 워드를 실수 단위로 되돌린 뒤 기준과 뺀다. raw 정수를 그대로 빼면 소수점 위치가 달라진다.
            error_value = reference - ($itor(sample) / OUTPUT_SCALE);
            signal_power += reference * reference;
            error_power += error_value * error_value;
        end
        if ($fscanf(fd, "%s", extra) == 1) $fatal(1, "Extra float reference logits");
        $fclose(fd);

        if (signal_power <= 0.0) $fatal(1, "Float reference logits have no signal power");
        if (error_power == 0.0) begin
            $display("[ PASS ] logit SNR = inf dB (minimum %.2f dB)", MIN_SNR_DB);
        end else begin
            // 50 dB는 로짓 전체의 전력비 기준이다. 특정 로짓 하나의 1 LSB 오차까지 배제하지는 않는다.
            snr_db = 10.0 * $log10(signal_power / error_power);
            if (!(snr_db >= MIN_SNR_DB))
                $fatal(1, "Logit SNR %.2f dB is below %.2f dB", snr_db, MIN_SNR_DB);
            $display("[ PASS ] logit SNR = %.2f dB (minimum %.2f dB)", snr_db, MIN_SNR_DB);
        end
    endtask

    task automatic check_exact_logits;
        int fd, want;
        string extra;
        fd = $fopen(exact_path, "r");
        if (!fd) $fatal(1, "Cannot open %s", exact_path);
        for (int i = 0; i < logit_count; i++) begin
            if ($fscanf(fd, "%d", want) != 1) $fatal(1, "Missing exact logit %0d", i);
            // 같은 순번의 부호 있는 정수 원값을 대조한다. SNR이 충분해도 한 워드가 1만 다르면 실패다.
            if (int'(feature[i]) !== want) $fatal(1, "Exact logit %0d: expected %0d, got %0d", i, want, feature[i]);
        end
        if ($fscanf(fd, "%s", extra) == 1) $fatal(1, "Extra exact logits");
        $fclose(fd);
        $display("[ PASS ] %s exact logits %0d/%0d", model_name, logit_count, logit_count);
    endtask
