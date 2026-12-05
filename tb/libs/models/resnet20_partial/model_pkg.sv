package model_pkg;
    import model_contract_pkg::*;
    function automatic string model_data_dir(string tb_dir);
        return {tb_dir, "/../libs/models/resnet20_partial/data"};
    endfunction

    // 전체 표를 포함하지만 뒤의 로더는 마지막 블록부터 골라 쓴다. 전체 ResNet-20 실행을 뜻하지 않는다.
    `include "model_program.svh"
    `include "model_data.svh"
endpackage
