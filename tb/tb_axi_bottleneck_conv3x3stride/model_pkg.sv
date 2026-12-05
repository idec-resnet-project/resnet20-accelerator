package model_pkg;
    import model_contract_pkg::*;

    localparam int INPUT_SIZE = 4;
    localparam int IN_CHANNELS = 2;
    localparam int OUT_CHANNELS = 2;
    localparam int KERNEL_SIZE = 3;
    localparam int STRIDE = 2;
    // 패딩 1과 stride 2로 4×4 입력에서 2×2 위치만 계산한다. 출력 2채널을 합쳐 8워드를 기대한다.
    localparam int PADDING = 1;
    localparam bit RELU_ENABLE = 1;
    localparam bit SEQUENTIAL_PAYLOADS = 0;

    `include "models/conv_model.svh"
endpackage
