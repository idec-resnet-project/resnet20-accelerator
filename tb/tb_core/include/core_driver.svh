    // --------------------------------
    // Input stream timing
    // --------------------------------
    task automatic idle(input int cycles);
        repeat (cycles) begin
            @(negedge clk);
            // 빈 클럭에는 선로에 이전 값이 남아도 in_enable이 0이어서 새 탭으로 세지 않는다.
            in_enable = 0;
        end
    endtask

    task automatic send_word(input word_t value, kernel, bias, input int index);
        @(negedge clk);
        in_enable = 1;
        in_data = value;
        kernel_data = kernel;
        bias_data = bias;
        // index가 음수면 아직 출력이 생기지 않는 입력이다. 결과를 낼 슬롯에서만 저장 주소를 예약한다.
        if (index >= 0) queue_output(index);
    endtask

    task automatic configure(input bit residual, relu, gap, input int taps, group_size);
        residual_enable = residual;
        relu_enable = relu;
        gap_enable = gap;
        mac_iteration = 16'(taps);
        gap_iteration = 16'(group_size);
    endtask

    // --------------------------------
    // Layer execution
    // --------------------------------
    task automatic run_affine(input int index);
        layer_t layer;
        tap_t address;
        int out_h, out_w, taps, bias_base, result_words;
        int output_word_index, expected_index;
        bit residual, use_gap;
        word_t value;
        longint budget;

        layer = layers[index];
        taps = layer.cin * layer.size * layer.size;
        out_h = output_extent(layer.height, layer.size, layer.stride, layer.pad);
        out_w = output_extent(layer.width, layer.size, layer.stride, layer.pad);
        residual = (layer.op & FLAG_RESIDUAL) != 0;
        use_gap = (layer.op & FLAG_GAP) != 0;
        // GAP은 채널마다 공간 전체를 평균 내므로 위치별 결과 대신 채널당 한 워드만 받는다.
        result_words = use_gap ? layer.cout : out_h * out_w * layer.cout;
        // 파일에는 모든 출력 채널의 커널이 먼저 오고, 바로 뒤에 채널별 bias가 한 워드씩 온다.
        bias_base = layer.weight_base + taps * layer.cout;
        if (layer.weight_base != weights_consumed)
            $fatal(1, "%s: weight consumption order mismatch", layer_name[index]);
        // 탭 수에 잔차 슬롯 하나를 더하고 유효 입력 사이의 빈 클럭까지 센다. 긴 레이어는 64비트로 계산해야 한다.
        budget = longint'(out_h) * out_w * layer.cout *
                 (longint'(taps) + int'(residual)) * (input_gap + 1) + CORE_PIPELINE_CYCLES + 1;
        begin_compare(layer_name[index], use_gap ? 1 : out_w, layer.cout, result_words, budget);
        configure(residual, (layer.op & FLAG_RELU) != 0, use_gap, taps, out_h * out_w);

        // Channel-major transmission also keeps each GAP window contiguous.
        // 한 채널의 모든 위치를 연속으로 보내야 GAP의 누적 창에 다른 채널 값이 섞이지 않는다.
        for (int oc = 0; oc < layer.cout; oc++) begin
            for (int y = 0; y < out_h; y++) begin
                for (int x = 0; x < out_w; x++) begin
                    output_word_index = output_index(y, x, oc, out_w, layer.cout);
                    expected_index = output_word_index;
                    if (use_gap)
                        // 채널의 마지막 공간 좌표에서만 GAP 출력 하나를 예약한다. oc는 평균을 저장할 채널 번호다.
                        expected_index = (y == out_h - 1 && x == out_w - 1) ? oc : -1;
                    for (int tap = 0; tap < taps; tap++) begin
                        address = schedule_tap(layer, y, x, oc, tap);
                        // 패딩도 탭 하나를 소비한다. 입력만 0으로 바꾸고 커널 주소와 탭 순서는 그대로 둔다.
                        value = address.padded ? 16'sd0 : feature[address.feature_index];
                        // bias는 첫 탭에서만 유효하다. 잔차가 없으면 끝 탭이 결과 주소까지 예약한다.
                        send_word(value, weights[address.kernel_index],
                                  tap == 0 ? weights[bias_base + oc] : 16'sd0,
                                  !residual && tap == taps - 1 ? expected_index : -1);
                        if (tap != taps - 1) idle(input_gap);
                    end
                    if (residual) begin
                        // 끝 탭 다음 유효 슬롯은 새 곱셈이 아니라 같은 출력 위치의 shortcut이다. 사이에 빈 클럭이 있어도 순서는 같다.
                        idle(input_gap);
                        send_word(shortcut[output_word_index], 0, 0, expected_index);
                    end
                    // 다음 위치의 첫 탭 앞에도 같은 간격을 둔다. 끝 탭 뒤 간격을 두 번 넣지 않도록 위에서 분기했다.
                    idle(input_gap);
                end
            end
        end
        finish_compare();
        // Projection writes the shortcut bank while the main path keeps its input.
        for (int i = 0; i < result_words; i++) begin
            // 투영 결과는 shortcut에만 쓴다. 본 경로의 다음 합성곱은 투영 전 feature에서 시작한다.
            if (layer.op == OP_PROJECTION) shortcut[i] = actual[i];
            else feature[i] = actual[i];
        end
        weights_consumed = bias_base + layer.cout;
    endtask

    // --------------------------------
    // Directed arithmetic checks
    // --------------------------------
    task automatic check_arithmetic;
        directed_expected[0] = 1;
        directed_expected[1] = -1;
        begin_compare("bias sampled once and signed ties", 2, 1, 2, 4 * (input_gap + 1) + CORE_PIPELINE_CYCLES + 1, 1);
        configure(0, 0, 0, 2, 0);
        // 첫 쌍의 합은 +512, 다음 쌍은 -512다. 둘째 탭의 bias 456을 무시해야 반올림한 결과가 +1, -1이다.
        send_word(1, 512, 1, -1);
        idle(input_gap);
        send_word(-2, 512, 456, 0);
        idle(input_gap);
        send_word(-1, 512, -1, -1);
        idle(input_gap);
        send_word(2, 512, 456, 1);
        finish_compare();

        directed_expected[0] = 32767;
        directed_expected[1] = -32768;
        begin_compare("MAC saturation", 2, 1, 2, 2 * (input_gap + 1) + CORE_PIPELINE_CYCLES + 1, 1);
        configure(0, 0, 0, 1, 0);
        send_word(32767, 32767, 0, 0);
        idle(input_gap);
        send_word(-32768, 32767, 0, 1);
        finish_compare();

        directed_expected[0] = -1;
        directed_expected[1] = 32767;
        begin_compare("skip timing and residual saturation", 2, 1, 2,
                      4 * (input_gap + 1) + CORE_PIPELINE_CYCLES + 1, 1);
        configure(1, 0, 0, 1, 0);
        // 첫 MAC의 포화값 32767에 다음 슬롯의 -32768을 더하면 -1이다. 다음 쌍은 32767+1을 다시 상한으로 포화시킨다.
        send_word(32767, 32767, 0, -1);
        idle(input_gap);
        send_word(-32768, 0, 0, 0);
        idle(input_gap);
        send_word(0, 0, 32767, -1);
        idle(input_gap);
        send_word(1, 0, 0, 1);
        finish_compare();
    endtask
