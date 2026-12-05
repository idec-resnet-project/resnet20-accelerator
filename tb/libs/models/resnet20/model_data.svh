    // --------------------------------
    // Model data files
    // --------------------------------

    function automatic int read_word(int fd, string path);
        int lo, hi;
        lo = $fgetc(fd);
        hi = $fgetc(fd);
        if (lo < 0 || hi < 0) $fatal(1, "Unexpected end of %s", path);
        // 파일은 하위 바이트부터 저장한다. 여기서는 부호를 해석하지 않고 16비트 전송 패턴을 복원한다.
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
        // ResNet-20은 INPUT부터 FC_OUT까지 30행을 순서대로 보낸다. 같은 연산 코드라도 현재 행의 크기 필드까지 맞아야 한다.
        for (int i = 0; i < $size(PROGRAM); i++) begin
            command = new;
            inst = PROGRAM[i];
            // MAC 행의 너비·높이는 커널 크기, 채널은 Cout이다. INPUT·SKIP은 특징 맵 크기와 Cin을 넣는다.
            command.instruction = pack_instruction(inst);
            command.result_count = stream_words(inst, RESULT);
            for (int s = FEATURE; s <= BIAS; s++)
                command.payload[s].words = new[stream_words(inst, model_stream_e'(s))];

            if (inst.op == OP_INPUT)
                // 32×32×3 입력은 파일의 HWC 순서 그대로 전송한다. 중간 특징 맵은 다시 보내지 않는다.
                command.payload[FEATURE].words = read_hex({data_dir, "/input_q5_10.hex"}, stream_words(inst, FEATURE));
            // 파일 포인터를 되감지 않는다. MAC 행마다 커널 다음에 바이어스를 읽고, SKIP처럼 워드가 없는 행은 건너뛴다.
            for (int s = KERNEL; s <= BIAS; s++) begin
                for (int j = 0; j < command.payload[s].words.size(); j++) begin
                    command.payload[s].words[j] = read_word(fd, weight_path);
                    words_read++;
                end
            end
            if (command.result_count != 0)
                // 최종 FC_OUT에서만 로짓 10개를 받는다. 이 경로는 정수 기준 파일이 아니라 SNR용 실수 기준 파일이다.
                command.reference_logits_path = {data_dir, "/reference_logits_float.txt"};
            cfg.commands.push_back(command);
        end
        if (words_read != 271690 || $fgetc(fd) >= 0)
            $fatal(1, "Expected exactly 543380 bytes in %s", weight_path);
        $fclose(fd);
        return cfg;
    endfunction
