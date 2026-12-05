    // --------------------------------
    // Model dimensions and opcodes
    // --------------------------------
    localparam int OP_SKIP = 128, OP_PROJECTION = 192;
    localparam int FLAG_RESIDUAL = 32, FLAG_RELU = 16, FLAG_GAP = 4;

    typedef logic signed [15:0] word_t;
    typedef struct packed {
        // weight_base는 바이트 주소가 아니라 16비트 워드 번호다. 커널과 bias 모두 이 단위로 센다.
        int op, width, height, cin, cout, size, stride, pad, weight_base;
    } layer_t;

    // --------------------------------
    // Layer descriptors and tensor buffers
    // --------------------------------
    layer_t layers[0:29];
    string layer_name[0:29];
    word_t weights[0:271689];
    word_t feature[0:MAX_TENSOR_WORDS-1];
    word_t shortcut[0:MAX_TENSOR_WORDS-1];
    int weights_consumed;

    // --------------------------------
    // Manifest and little-endian weights
    // --------------------------------
    task automatic read_model(input string weight_path);
        int fd, lo, hi, offset;
        string name, extra;
        layer_t layer;
        fd = $fopen(manifest_path, "r");
        if (!fd) $fatal(1, "Cannot open model layers.txt");
        offset = 0;
        for (int i = 0; i < layer_count; i++) begin
            // 이름과 정수 아홉 개가 한 레이어다. 필드가 부족하면 뒤의 주소 계산에 쓰기 전에 중단한다.
            if ($fscanf(fd, "%s %d %d %d %d %d %d %d %d %d", name, layer.op,
                        layer.width, layer.height, layer.cin, layer.cout, layer.size,
                        layer.stride, layer.pad, layer.weight_base) != 10)
                $fatal(1, "Invalid layer descriptor %0d", i);
            // 앞 레이어의 커널과 bias를 모두 소비한 다음 주소에서 이 레이어가 시작해야 한다.
            if (layer.weight_base != offset)
                $fatal(1, "%s: unexpected weight offset %0d", name, layer.weight_base);
            offset += layer.cin * layer.cout * layer.size * layer.size + layer.cout;
            layers[i] = layer;
            layer_name[i] = name;
        end
        // 합계가 맞아도 레이어 목록에 남는 토큰이 있으면 다른 형식이나 다른 모델로 보고 중단한다.
        if (offset != weight_words || $fscanf(fd, "%s", extra) == 1)
            $fatal(1, "Layer manifest length or total weight count mismatch");
        $fclose(fd);

        fd = $fopen(weight_path, "rb");
        if (!fd) $fatal(1, "Cannot open %s", weight_path);
        for (int i = 0; i < weight_words; i++) begin
            // 리틀엔디언 파일이라 낮은 바이트가 먼저 온다. 두 번 모두 읽은 뒤에야 16비트 가중치 하나가 된다.
            lo = $fgetc(fd);
            hi = $fgetc(fd);
            if (lo < 0 || hi < 0) $fatal(1, "Truncated weight.bin at word %0d", i);
            weights[i] = {hi[7:0], lo[7:0]};
        end
        // 정해진 개수를 읽은 바로 다음 바이트가 EOF여야 한다. 앞부분만 같은 더 긴 파일도 거른다.
        if ($fgetc(fd) >= 0) $fatal(1, "Extra bytes in weight.bin");
        $fclose(fd);
    endtask

    // --------------------------------
    // Tensor vector loader
    // --------------------------------
    task automatic read_tensor_hex(input string path, input int count,
                            output word_t target[0:MAX_TENSOR_WORDS-1]);
        int fd;
        logic [31:0] value;
        string extra;
        if (count < 1 || count > MAX_TENSOR_WORDS) $fatal(1, "Invalid size for %s", path);
        fd = $fopen(path, "r");
        if (!fd) $fatal(1, "Cannot open %s", path);
        for (int i = 0; i < count; i++) begin
            // 32비트로 읽은 값이 X/Z이거나 0xffff를 넘으면 거른다. 바로 16비트에 넣으면 범위를 넘긴 상위 비트가 잘릴 수 있다.
            if ($fscanf(fd, "%h", value) != 1 || $isunknown(value) || value > 32'hffff)
                $fatal(1, "%s: invalid or missing word %0d", path, i);
            target[i] = value[15:0];
        end
        if ($fscanf(fd, "%s", extra) == 1) $fatal(1, "%s: extra words", path);
        $fclose(fd);
    endtask
