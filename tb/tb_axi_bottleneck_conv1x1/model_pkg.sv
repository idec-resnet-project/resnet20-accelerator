package model_pkg;
    import model_contract_pkg::*;

    localparam int INPUT_SIZE = 8;
    localparam int IN_CHANNELS = 3;
    localparam int OUT_CHANNELS = 4;
    localparam int KERNEL_SIZE = 1;
    localparam int STRIDE = 1;
    localparam int PADDING = 0;
    localparam bit RELU_ENABLE = 0;
    // 파형에서 입력 순서를 추적할 수 있게 순번을 Q5.10 원시 워드로 보낸다. 실수 1, 2, 3을 인코딩한 값은 아니다.
    localparam bit SEQUENTIAL_PAYLOADS = 1;

    `include "models/conv_model.svh"
endpackage
