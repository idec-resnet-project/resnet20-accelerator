`timescale 1ns/1ps

// AXI를 거치지 않고 코어에 모델 입력을 넣어 산술 경계와 최종 로짓을 검증한다.
module tb_core;
    localparam int OP_INPUT = 1, MAX_TENSOR_WORDS = 16384;
    int layer_count, weight_words, logit_count;
    string model_name, manifest_path, exact_path;
    string data_dir;
    localparam int OUTPUT_FRAC_BITS  = 10;
    // Conservative drain for the packed MAC, serial shortcut and 16 GAP divide stages.
    // 40클럭은 마지막 입력 뒤 출력을 더 지켜보는 여유다. 각 연산의 지연이 40클럭이라는 뜻은 아니다.
    localparam int CORE_PIPELINE_CYCLES = 40;
    localparam int CORE_FRAC_BITS = 10;

    // --------------------------------
    // Clock and reset
    // --------------------------------
    logic clk  = 0;
    logic nrst = 0;

    // --------------------------------
    // Core interface
    // --------------------------------
    // Layer configuration
    logic residual_enable = 0;
    logic relu_enable     = 0;
    logic gap_enable      = 0;
    logic [15:0] mac_iteration = 0;
    logic [15:0] gap_iteration = 0;

    // Input stream
    logic               in_enable   = 0;
    logic signed [15:0] in_data     = 0;
    logic signed [15:0] kernel_data = 0;
    logic signed [15:0] bias_data   = 0;

    // Output stream
    wire               out_enable;
    wire signed [15:0] out_data;

    int input_gap = 0;

    always #5 clk = ~clk;

    // MAC은 항상 켜고 일반 풀링은 끈다. 잔차 합산·ReLU·GAP은 레이어 설정을 따른다.
    core dut (
        .clk               (clk),
        .nrst              (nrst),

        // Configuration
        .mac_enable        (1'b1),
        .mac_iteration     (mac_iteration),
        .residual_enable   (residual_enable),
        .relu_enable       (relu_enable),
        .pooling_enable    (1'b0),
        .pooling_iteration (16'd0),
        .gap_enable        (gap_enable),
        .gap_iteration     (gap_iteration),

        // Input
        .in_enable         (in_enable),
        .in_data           (in_data),
        .kernel_data       (kernel_data),
        .bias_data         (bias_data),

        // Output
        .out_enable        (out_enable),
        .out_data          (out_data)
    );

    // --------------------------------
    // Model, schedule, and checking
    // --------------------------------
    `include "core_model.svh"
    `include "data_schedule.svh"
    `include "core_scoreboard.svh"
    `include "core_driver.svh"

    // --------------------------------
    // Inference sequence
    // --------------------------------
    task automatic run_model;
        layer_t layer;
        time start_time;
        start_time = $time;

        // 입력 레이어는 Q5.10 텐서를 읽고, SKIP은 잔차용 사본을 남긴다. 나머지 레이어는 run_affine이 코어에 공급한다.
        for (int i = 0; i < layer_count; i++) begin
            layer = layers[i];
            case (layer.op)
                OP_INPUT: begin
                    read_tensor_hex({data_dir, "/input_q5_10.hex"}, layer.width * layer.height * layer.cin,
                             feature);
                end

                OP_SKIP: begin
                    // Preserve the identity shortcut before updating feature.
                    // 다음 합성곱이 feature를 덮어쓰기 전에 같은 HWC 주소로 잔차 입력을 복사한다.
                    for (int j = 0; j < layer.width * layer.height * layer.cin; j++)
                        shortcut[j] = feature[j];
                end

                default: run_affine(i);
            endcase
        end

        // 클럭 주기가 10 ns라서 경과 시간을 10으로 나눈다. AXI 전송, PS 실행 시간이나 배선 후 타이밍은 이 수치에 없다.
        $display("[ PERF ] %s model cycles=%0d (includes configuration, bubbles and drains)", model_name, ($time-start_time)/10);
        // 가중치를 덜 읽거나 더 읽은 경우는 최종 로짓이 맞아도 실패로 본다.
        if (weights_consumed != weight_words)
            $fatal(1, "Consumed %0d bytes, expected %0d", 2 * weights_consumed, 2 * weight_words);
        $display("[ PASS ] %s consumed %0d weight bytes", model_name, 2 * weights_consumed);
    endtask

    // --------------------------------
    // Test entry point
    // --------------------------------
    initial begin : test
        string weight_path;
        // 모델별 레이어 수, 가중치 워드 수, 로짓 수가 이후 검사의 기준이다.
        if (!$value$plusargs("MODEL=%s", model_name)) model_name = "resnet20";
        case (model_name)
            "resnet20": begin layer_count = 30; weight_words = 271690; logit_count = 10; end
            "toy": begin layer_count = 5; weight_words = 291; logit_count = 3; end
            default: $fatal(1, "Unknown model %s", model_name);
        endcase
        data_dir = {"tb/libs/models/", model_name, "/data"};
        // Toy는 코어 시험용 레이어 목록을 따로 쓴다. 정수 기준 파일은 가중치 파일과 별도로 고른다.
        manifest_path = model_name == "toy" ? "verification/core/toy-layers.txt" : {data_dir,"/layers.txt"};
        if (!$value$plusargs("EXACT=%s", exact_path)) exact_path = {"verification/core/",model_name,"-exact.txt"};
        // 내부 누산 결과가 지나가는 신호의 폭을 확인한다. 폭이 맞아도 반올림과 포화가 맞는지는 뒤에서 따로 본다.
        if ($bits(dut.u_mac.u_member.proc_data) != 48) $fatal(1, "DUT accumulator path is not 48 bits");
        if (!$value$plusargs("weight_path=%s", weight_path))
            weight_path = {data_dir, "/weight.bin"};
        if ($value$plusargs("input_gap=%d", input_gap) && input_gap < 0)
            $fatal(1, "input_gap must be nonnegative");
        if (OUTPUT_FRAC_BITS < 0 || OUTPUT_FRAC_BITS > 15)
            $fatal(1, "OUTPUT_FRAC_BITS must be between 0 and 15");
        weights_consumed = 0;
        $display("[ INFO ] %s Q5.10 input_gap=%0d output_frac_bits=%0d",
                 model_name, input_gap, OUTPUT_FRAC_BITS);

        read_model(weight_path);
        check_schedule();
`ifdef TB_CORE_POST_SYNTHESIS
        // The Vivado global startup reset holds the primitives for 100 ns.
        // 합성 후 벤치에서만 전역 리셋 100 ns를 넘긴다. 일반 RTL 시험에는 이 대기가 없다.
        repeat (11) @(negedge clk);
`endif
        repeat (3) @(negedge clk);
        nrst = 1;
        // 모델을 실행하기 전에 바이어스 샘플링, 반올림, 포화, 잔차 합산을 따로 검사한다.
        check_arithmetic();
        run_model();
        $write("[ INFO ] Q%0d.%0d logits:", 15 - OUTPUT_FRAC_BITS, OUTPUT_FRAC_BITS);
        for (int i = 0; i < logit_count; i++) begin
            feature[i] = format_logit(feature[i]);
            $write(" %0d", feature[i]);
        end
        $display("");
        // 부동소수점 기준과의 SNR뿐 아니라 정수 기준과 로짓별로 정확히 일치하는지도 본다.
        check_logit_snr();
        check_exact_logits();
        idle(2);
        // 이 PASS는 선택한 모델 입력의 코어 출력까지다. 중간 텐서 전체, AXI 핸드셰이크, 보드 동작은 검사하지 않는다.
        $display("[ PASS ] ALL TESTS PASSED");
        $finish;
    end
endmodule
