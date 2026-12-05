package tb_axi_bottleneck_pkg;
    import uvm_pkg::*;
    import model_contract_pkg::*;

    `include "uvm_macros.svh"

    bit test_failed;

    function automatic void test_error(string id, string message);
        // 이 오류는 UVM 리포트 카운터 대신 test_failed에 남는다. 테스트 종료 시 두 경로를 모두 확인한다.
        test_failed = 1;
        $display("[ ERROR ] [%s] %s", id, message);
    endfunction

    function automatic void test_fatal(string id, string message);
        test_failed = 1;
        $display("[ FATAL ] [%s] %s", id, message);
        $finish;
    endfunction

    // Bus agents
    `include "uvm/axi_lite/axi_lite_agent.svh"
    `include "uvm/axis/axis_agent.svh"

    // Scoreboard and environment
    `include "uvm/bottleneck_scoreboard.svh"
    `include "uvm/bottleneck_env.svh"

    // Sequences and tests
    `include "uvm/sequences/model_run_seq.svh"
    `include "uvm/tests/model_tests.svh"
endpackage
