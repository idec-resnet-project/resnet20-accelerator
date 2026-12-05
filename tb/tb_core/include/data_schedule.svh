    // --------------------------------
    // Tensor addresses
    // --------------------------------
    typedef struct packed {
        int feature_index;
        int kernel_index;
        bit padded;
    } tap_t;

    function automatic int output_extent(input int extent, size, stride, pad);
        // 양쪽 패딩을 더한 길이에서 커널 폭을 뺀 뒤 stride로 나눈다. 나머지는 창 하나가 더 들어가지 않아 버린다.
        return (extent + 2 * pad - size) / stride + 1;
    endfunction

    function automatic int output_index(input int y, x, oc, width, channels);
        // HWC에서는 같은 픽셀의 채널이 연속이다. 픽셀 번호에 채널 수를 곱한 뒤 oc를 더한 워드 주소다.
        return (y * width + x) * channels + oc;
    endfunction

    function automatic tap_t schedule_tap(input layer_t layer, input int y, x, oc, tap);
        tap_t address;
        int area, ic, iy, ix;
        // Kernel taps traverse ic, ky, and kx. Feature storage is HWC.
        area = layer.size * layer.size;
        // 탭 번호를 커널 면적으로 나눈 몫이 입력 채널이다. 나머지를 행과 열로 나누면 커널 안의 위치가 나온다.
        ic = tap / area;
        // 출력 좌표에 stride를 곱해 창의 시작점을 찾고 pad를 뺀다. 위·왼쪽 테두리에서 음수 좌표가 나올 수 있다.
        iy = y * layer.stride + (tap % area) / layer.size - layer.pad;
        ix = x * layer.stride + tap % layer.size - layer.pad;
        address.padded = iy < 0 || iy >= layer.height || ix < 0 || ix >= layer.width;
        // 범위 밖 좌표는 읽을 주소가 없어 -1로 둔다. 호출자는 padded를 먼저 보고 feature 대신 0을 보낸다.
        address.feature_index = address.padded ? -1 :
                                output_index(iy, ix, ic, layer.width, layer.cin);
        // 출력 채널 하나가 차지하는 가중치는 cin × 커널 면적이다. 패딩이어도 같은 탭의 가중치 주소는 유효하다.
        address.kernel_index = layer.weight_base + oc * layer.cin * area + tap;
        return address;
    endfunction

    // --------------------------------
    // Address and padding checks
    // --------------------------------
    task automatic check_schedule;
        layer_t layer;
        tap_t address;
        layer = '{80, 4, 4, 2, 3, 3, 2, 1, 100};
        // 첫 탭은 입력 (-1,-1)로 패딩이지만 oc=1의 첫 커널 주소는 100+18=118이다.
        address = schedule_tap(layer, 0, 0, 1, 0);
        if (!address.padded || address.feature_index != -1 || address.kernel_index != 118)
            $fatal(1, "Schedule: padding or output-channel kernel offset");
        // 탭 13은 둘째 입력 채널의 커널 중앙이다. 입력 (0,0)의 채널 1은 HWC 주소 1, 가중치는 118+13이다.
        address = schedule_tap(layer, 0, 0, 1, 13);
        if (address.padded || address.feature_index != 1 || address.kernel_index != 131)
            $fatal(1, "Schedule: input-channel or kernel tap offset");
        // stride 2에서 출력 (1,1)의 첫 탭은 입력 (1,1)의 채널 0이다. 입력 주소 10과 출력 HWC 주소 11을 따로 본다.
        address = schedule_tap(layer, 1, 1, 2, 0);
        if (address.padded || address.feature_index != 10 || address.kernel_index != 136 ||
            output_index(1, 1, 2, 2, 3) != 11 || output_extent(4, 3, 2, 1) != 2)
            $fatal(1, "Schedule: stride or HWC indexing");
        $display("[ PASS ] schedule addressing and padding");
    endtask
