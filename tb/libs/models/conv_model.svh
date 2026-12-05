    localparam int OUTPUT_SIZE = (INPUT_SIZE + 2 * PADDING - KERNEL_SIZE) / STRIDE + 1;
    localparam int SCALE = 1024; // Q5.10
    // Keep the sequential feature trace while exercising Q5.10 output precision.
    localparam int SEQUENTIAL_WEIGHT_SCALE = 32;

    localparam bit [31:0] OP_INPUT  = 32'h01;
    localparam bit [31:0] OP_OUTPUT = 32'h02;
    localparam bit [31:0] OP_RELU   = 32'h10;
    localparam bit [31:0] OP_MAC    = 32'h40;

    function automatic string model_data_dir(string tb_dir);
        // The simulator runs in the per-test log directory.
        return ".";
    endfunction

    function automatic bit [31:0] instruction_word(bit [31:0] op,
                                                     int size, channels, padding,
                                                     int stride = 1);
        return op | ((stride - 1) << 8) | (padding << 9) | ((size - 1) << 10) |
               ((size - 1) << 16) | ((channels - 1) << 22);
    endfunction

    function automatic void write_reference(model_command load, model_command conv);
        int fd, iy, ix, feature_index, kernel_index;
        real sum;

        // 이 비교용 TB는 자기 입력과 가중치로 실수 기준 파일을 실행 디렉터리에 만든다. R7 고정 로짓 파일을 읽는 경로가 아니다.
        fd = $fopen(conv.reference_logits_path, "w");
        if (!fd) $fatal(1, "Cannot write %s", conv.reference_logits_path);
        // Feature and result streams are channel-major. X varies fastest.
        for (int oc = 0; oc < OUT_CHANNELS; oc++) begin
            for (int y = 0; y < OUTPUT_SIZE; y++) begin
                for (int x = 0; x < OUTPUT_SIZE; x++) begin
                    sum = $itor(conv.payload[BIAS].words[oc]) / SCALE;
                    for (int ic = 0; ic < IN_CHANNELS; ic++) begin
                        for (int ky = 0; ky < KERNEL_SIZE; ky++) begin
                            for (int kx = 0; kx < KERNEL_SIZE; kx++) begin
                                iy = y * STRIDE + ky - PADDING;
                                ix = x * STRIDE + kx - PADDING;
                                // 입력 범위 밖의 탭은 곱을 더하지 않는다. 패딩 위치에 0을 넣은 것과 같다.
                                if (iy >= 0 && iy < INPUT_SIZE && ix >= 0 && ix < INPUT_SIZE) begin
                                    // 특징 맵은 채널→행→열, 커널은 출력 채널→입력 채널→행→열 순서이며 열 인덱스가 가장 빨리 변한다.
                                    feature_index = (ic * INPUT_SIZE + iy) * INPUT_SIZE + ix;
                                    kernel_index = ((oc * IN_CHANNELS + ic) * KERNEL_SIZE + ky) *
                                                   KERNEL_SIZE + kx;
                                    sum += ($itor(load.payload[FEATURE].words[feature_index]) / SCALE) *
                                           ($itor(conv.payload[KERNEL].words[kernel_index]) / SCALE);
                                end
                            end
                        end
                    end
                    $fdisplay(fd, "%.17g", (RELU_ENABLE && sum < 0.0) ? 0.0 : sum);
                end
            end
        end
        $fclose(fd);
    endfunction

    function automatic model_run_config build_model_config(
        string data_dir,
        string reference_path = "reference_conv_float.txt"
    );
        model_run_config cfg = new;
        model_command load = new;
        model_command conv = new;

        load.instruction = instruction_word(OP_INPUT, INPUT_SIZE, IN_CHANNELS, 0);
        load.payload[FEATURE].words = new[INPUT_SIZE * INPUT_SIZE * IN_CHANNELS];
        // Sequential payloads use raw Q5.10 words for waveform inspection.
        foreach (load.payload[FEATURE].words[i])
            load.payload[FEATURE].words[i] = SEQUENTIAL_PAYLOADS ? i + 1 :
                                            ((i * 7) % 19 - 9) * (SCALE / 8);

        // 합성곱 직후 특징 맵 전체를 내보내는 독립 시험 명령이다. R7은 Toy·ResNet 표의 해당 순번과 맞는 명령만 받는다.
        conv.instruction = instruction_word(OP_MAC | OP_OUTPUT | (RELU_ENABLE ? OP_RELU : 0),
                                            KERNEL_SIZE, OUT_CHANNELS, PADDING, STRIDE);
        conv.payload[KERNEL].words = new[OUT_CHANNELS * IN_CHANNELS * KERNEL_SIZE * KERNEL_SIZE];
        foreach (conv.payload[KERNEL].words[i])
            conv.payload[KERNEL].words[i] = SEQUENTIAL_PAYLOADS ? (i + 1) * SEQUENTIAL_WEIGHT_SCALE :
                                           ((i * 5) % 11 - 5) * (SCALE / 8);
        conv.payload[BIAS].words = new[OUT_CHANNELS];
        foreach (conv.payload[BIAS].words[i])
            conv.payload[BIAS].words[i] = SEQUENTIAL_PAYLOADS ? (i + 1) * SEQUENTIAL_WEIGHT_SCALE :
                                         ((i % 2 == 0) ? -SCALE / 4 : SCALE / 8) * (1 + i / 2);
        conv.result_count = OUTPUT_SIZE * OUTPUT_SIZE * OUT_CHANNELS;
        conv.reference_logits_path = {data_dir, "/", reference_path};
        write_reference(load, conv);

        cfg.commands.push_back(load);
        cfg.commands.push_back(conv);
        return cfg;
    endfunction
