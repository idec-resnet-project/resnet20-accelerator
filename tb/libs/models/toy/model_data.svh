    // --------------------------------
    // Model data files
    // --------------------------------

    function automatic int read_word(int fd, string path);
        int lo, hi;
        lo = $fgetc(fd);
        hi = $fgetc(fd);
        if (lo < 0 || hi < 0) $fatal(1, "Unexpected end of %s", path);
        // 하위 바이트를 먼저 읽어 16비트 전송 패턴을 복원한다. 파일의 두 바이트가 스트림 한 워드다.
        return (hi << 8) | lo;
    endfunction

    function automatic model_words_t read_hex(string path, int count);
        model_words_t words;
        int fd, word_value;
        string extra;
        fd = $fopen(path, "r");
        if (!fd) $fatal(1, "Cannot open %s", path);
        words = new[count];
        foreach (words[i]) begin
            if ($fscanf(fd, "%h", word_value) != 1 || word_value < 0 || word_value > 'hffff)
                $fatal(1, "Invalid word %0d in %s", i, path);
            words[i] = word_value;
        end
        if ($fscanf(fd, "%s", extra) == 1) $fatal(1, "Extra data in %s", path);
        $fclose(fd);
        return words;
    endfunction

    // --------------------------------
    // Model command payloads and expected results
    // --------------------------------
    function automatic model_run_config build_model_config(string data_dir);
        model_run_config cfg = new;
        model_command command;
        instruction_t inst;
        int fd, words_read;
        string weight_path = {data_dir, "/weight.bin"};

        fd = $fopen(weight_path, "rb");
        if (!fd) $fatal(1, "Cannot open %s", weight_path);
        words_read = 0;
        // Toy는 INPUT → SKIP_CONV → CONV_RELU → RESIDUAL_GAP → FC_OUT 순서다. 투영과 첫 주 경로 합성곱은 같은 입력을 쓴다.
        for (int i = 0; i < $size(PROGRAM); i++) begin
            command = new;
            inst = PROGRAM[i];
            // MAC 행에는 커널 크기와 Cout을 넣고, INPUT에는 특징 맵 크기와 Cin을 넣는다. 크기 필드는 1을 빼서 저장한다.
            command.instruction = pack_instruction(inst);
            command.result_count = stream_words(inst, RESULT);
            for (int s = FEATURE; s <= BIAS; s++)
                command.payload[s].words = new[stream_words(inst, model_stream_e'(s))];

            if (inst.op == OP_INPUT)
                // 8×8×3 입력 192워드는 파일 순서 그대로 보낸다. 투영을 끝낸 뒤 같은 입력을 다시 전송하지 않는다.
                command.payload[FEATURE].words = read_hex({data_dir, "/input_q5_10.hex"}, stream_words(inst, FEATURE));
            // 각 MAC 행의 커널을 먼저, 그 행의 바이어스를 다음에 읽는다. 다음 행은 같은 파일 위치에서 이어 읽는다.
            for (int s = KERNEL; s <= BIAS; s++) begin
                for (int j = 0; j < command.payload[s].words.size(); j++) begin
                    command.payload[s].words[j] = read_word(fd, weight_path);
                    words_read++;
                end
            end
            if (command.result_count != 0)
                // 마지막 FC_OUT의 출력은 로짓 3개다. 정수 기준 워드와 달리 이 파일은 SNR 비교용이다.
                command.reference_logits_path = {data_dir, "/reference_logits_float.txt"};
            cfg.commands.push_back(command);
        end
        if (words_read != WEIGHT_WORDS || $fgetc(fd) >= 0)
            $fatal(1, "Expected exactly %0d bytes in %s", 2 * WEIGHT_WORDS, weight_path);
        $fclose(fd);
        return cfg;
    endfunction
