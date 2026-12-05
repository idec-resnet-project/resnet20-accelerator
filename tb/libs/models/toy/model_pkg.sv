package model_pkg;
    import model_contract_pkg::*;
    // 바이트 수가 아니라 커널과 바이어스를 합친 16비트 워드 수다. 파일 크기는 582바이트다.
    localparam int WEIGHT_WORDS = 291;

    function automatic string model_data_dir(string tb_dir);
        return {tb_dir, "/../libs/models/toy/data"};
    endfunction

    `include "models/toy/model_program.svh"
    `include "models/toy/model_data.svh"
endpackage
