// R2 v2_resnet: command-checked Toy and ResNet-20 schedules.
// CPU가 보낸 명령을 고정 레이어 순서와 대조하고, DMA 수신부터 코어 입력 공급과 결과 반출까지 제어한다.
module controller #(
    // bitwidth 
    parameter integer CONFIG_BITWIDTH               = 32,
    parameter integer BITWIDTH_MAC_ITERATION        = 16,
    parameter integer BITWIDTH_POOLING_ITERATION    = 16,
    parameter integer BITWIDTH_GAP_ITERATION        = 16,
    parameter integer LAYER_DEPTH                   = 30,
    parameter integer BRAM_FEATRE_CAPACITY          = 14,
    parameter integer BRAM_KERNEL_CAPACITY          = 16,
    parameter integer BRAM_BIAS_CAPACITY            = 6,
    parameter integer CONFIG_DATA_BITWIDTH          = 6,
    //parameter integer CONFIG_DATA_BITWIDTH          = 7,
    parameter integer ADDR_BITWIDTH                 = 3   
)(
    input  wire                                  clk,
    input  wire                                  nrst,

    // config
    input  wire [CONFIG_BITWIDTH-1:0]            cfg,
    input  wire                                  cfg_enable,        // 2차: AXI-Lite 쓰기 1클럭 뒤 1클럭 펄스
    output wire [3:0]                            cfg_response_out,  // 2차: 입력 cfg_response는 뺌 (읽기 [31:28]로 나감)
    output wire                                  mac_enable,
    output wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,
    output wire                                  residual_enable,
    output wire                                  relu_enable,
    output wire                                  pooling_enable,
    output wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    output wire                                  gap_enable,
    output wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,
    output wire                                  end_of_file,
    
    // core input
    output reg                                   in_enable,         // 2차: 실제로 구동 (BRAM 데이터와 맞춰 1클럭 늦게)
    output reg                                   feed_pad,          // 2차: 이 클럭 core in_data = 0 (padding)
    output reg                                   feed_skip,         // 2차: 이 클럭 core in_data = RB (shortcut)
    input  wire                                  out_enable,
    
    // DMA feature                                                  // 2차: dma_*_start 는 뺌 (TB DMA는 명령 뒤 바로 보냄)
    input  wire                                  dma_feature_valid,
    output wire                                  dma_feature_ready,
    input  wire                                  dma_feature_last,

    // DMA kernel
    input  wire                                  dma_kernel_valid,
    output wire                                  dma_kernel_ready,
    input  wire                                  dma_kernel_last,

    // DMA bias
    input  wire                                  dma_bias_valid,
    output wire                                  dma_bias_ready,
    input  wire                                  dma_bias_last,
    
    // DMA output
    output wire                                  dma_result_valid,
    input  wire                                  dma_result_ready,
    output wire                                  dma_result_last,
    
    // 2차: fmem_rd_valid/ready, kmem_rd_valid/ready, rmem_wr_valid/ready 대신 BRAM 주소·쓰기 포트.
    //      BRAM(buffer.v)에는 핸드셰이크가 없고 주소 다음 클럭에 데이터가 나온다.
    // Feature buffer FB0/FB1
    output wire                                  fmem_wr_en,
    output wire                                  fmem_wr_bank,      // 0: FB0, 1: FB1
    output wire                                  fmem_wr_dma,       // 1: DMA 데이터, 0: core 결과
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_wr_addr,
    output wire                                  fmem_rd_bank,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_rd_addr,
    // Kernel buffer
    output wire                                  kmem_wr_en,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_wr_addr,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_rd_addr,
    // Bias buffer
    output wire                                  bmem_wr_en,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_wr_addr,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_rd_addr,
    // Residual buffer
    output wire                                  rmem_wr_en,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_wr_addr,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_rd_addr

);
    localparam BITWIDTH_CNT = 32;
    localparam integer BITWIDTH_SIZE = CONFIG_DATA_BITWIDTH + 1;  // 2차: toy_cfg 한 칸 폭
    // FSM - for one-hot encoding
    typedef enum logic [7:0] {
        STATE_IDLE          = 8'b00000001,
        STATE_DECODE        = 8'b00000010,
        STATE_IN_FEATURE    = 8'b00000100,
        STATE_IN_PARAM      = 8'b00001000,
        STATE_RUN           = 8'b00010000,
        STATE_DRAIN         = 8'b00100000,
        STATE_OUTPUT        = 8'b01000000,
        STATE_ERROR         = 8'b10000000
    } state_t;

    typedef enum logic [3:0] { 
        RESP_IDLE           = 4'b0000,
        RESP_DONE           = 4'b0001,
        RESP_INPUT          = 4'b0010,
        RESP_RUN            = 4'b0100,
        RESP_OUTPUT         = 4'b0110,
        RESP_DECODE_ERROR   = 4'b1000, // error case : 의미는 크게 없고 Wave 편의로 그냥 추가함. 
        RESP_INPUT_ERROR    = 4'b1010,
        RESP_RUN_ERROR      = 4'b1100,
        RESP_OUTPUT_ERROR   = 4'b1110
    }response_t;

    typedef enum logic [3:0] { 
        MAC_IDLE                    = 4'd0,
        MAC_INPUT                   = 4'd1,
        MAC_CONV                    = 4'd2,
        MAC_SKIP                    = 4'd3,
        MAC_CONV_RELU               = 4'd4,
        MAC_CONV_REDSIDUAL_RELU     = 4'd5,
        MAC_SKIP_CONV               = 4'd6, // error case : 의미는 크게 없고 Wave 편의로 그냥 추가함. 
        MAC_CONV_REDSIDUAL_RELU_GAP = 4'd7,
        MAC_FC_OUT                  = 4'd8
    }network_t;

    typedef struct packed {
        logic [3:0]  PL_state;       // [31:28]  읽기 시 상태 응답 자리
        logic [17:0] size;           // [27:10]  {C-1, H-1, W-1}, 각 6비트
        logic        padding;        // [9]      padding (0~1)
        logic        stride;         // [8]      stride-1 (1~2)
        logic        is_skip;        // [7]      if (is_skip == 1) save core output in residual buffer
        logic [4:0]  core_enable;    // [6:2]    {mac, residual, relu, pooling, GAP}
        logic        output_enable;  // [1]
        logic        input_enable;   // [0]
    } op_code_t;

    // wire & reg
    // --------------------------------
    // FSM
    state_t     state_now;       // current
    response_t  resp_state;     // response
    network_t   layer_state,decoded_command;    // layer status
    
    reg [CONFIG_BITWIDTH-1:0]               cfg_update;
    reg [BITWIDTH_MAC_ITERATION-1:0]        counter_iteration_mac;   // 2차: 출력 하나 안에서 몇 번째 MAC 항인지

    reg  cfg_enable_past;                    // 2차: 선언 추가
    wire cfg_transition;
    wire feature_end, run_end, drain_end, dma_result_last_hk, cmd_done;   // 2차: 쓰는 것만 남김
    reg output_end;
    wire [BITWIDTH_CNT-1:0] feature_last_index;
    wire [BITWIDTH_CNT-1:0] kernel_last_index;
    wire [BITWIDTH_CNT-1:0] bias_last_index;
    wire [BITWIDTH_CNT-1:0] result_last_index;

    
    reg kernel_done, bias_done;
    reg fmem_active_bank;                                 // 2차: 메인 feature가 있는 FB (ping-pong)
    
    // counter
    reg [BITWIDTH_CNT-1 :0] cnt_feature;
    reg [BITWIDTH_CNT-1 :0] cnt_kernel;
    reg [BITWIDTH_CNT-1 :0] cnt_bias;
    reg [BITWIDTH_CNT-1 :0] cnt_output;      // 2차: BRAM에 쓴 결과 수
    reg [BITWIDTH_CNT-1 :0] cnt_result;      // 2차: DMA로 보낸 결과 수 (선언 추가)
    localparam integer BITWIDTH_LAYER_CNT = $clog2((LAYER_DEPTH < 30 ? 30 : LAYER_DEPTH) + 1);
    reg [BITWIDTH_LAYER_CNT-1:0] cnt_layer;

    // 고정 레이어 규격: 각 표 행의 상수로 출력 크기, MAC 반복 수, 버퍼의 마지막 인덱스를 미리 정한다.
    // These products have literal LUT-row arguments: no run-time size multipliers.
    typedef struct packed {
        logic [BITWIDTH_SIZE-1:0] ow, oh;
        logic [2:0] log_w, shift_ci;
        logic [BITWIDTH_MAC_ITERATION-1:0] mac_n;
        logic [BITWIDTH_GAP_ITERATION-1:0] pixels;
        logic [BITWIDTH_CNT-1:0] f_last, k_last, results;
    } limits_t;
    function automatic limits_t limits(input integer k,w,h,ci,co,pad,step);
        limits_t q;
        integer ow,oh;
        ow = ((w+2*pad-k) >> step)+1;
        oh = ((h+2*pad-k) >> step)+1;
        q.ow=ow; q.oh=oh; q.log_w=$clog2(w); q.shift_ci=(ci==3)?1:$clog2(ci);
        q.mac_n=k*k*ci; q.pixels=ow*oh;
        q.f_last=w*h*ci-1; q.k_last=k*k*ci*co-1; q.results=ow*oh*co;
        return q;
    endfunction
    limits_t lim;
    // A row describes the command on the bus and the HWC geometry used by the datapath.
    typedef struct packed {
        logic [27:0] command;
        logic [2:0] kernel_size;
        logic [6:0] width, height, cin, cout;
        limits_t lim;
    } layer_cfg_t;
    function automatic layer_cfg_t row(input logic [27:0] cmd,input logic [2:0] k,input logic [6:0] w,h,ci,co);
        return {cmd,k,w,h,ci,co,limits(k,w,h,ci,co,cmd[9],cmd[8])};
    endfunction
    layer_cfg_t layer_cfg;
    logic resnet_program;
    logic [BITWIDTH_SIZE-1:0] input_width, input_height, input_channel, output_channel;
    logic [BITWIDTH_SIZE-1:0] size_kernel;

    // 고정 명령 검증: INPUT은 항상 0번 행을 검사하고, 이후 명령은 선택한 프로그램의 현재 행과 하위 28비트가 일치해야 한다.
    localparam logic [27:0] RESNET_INPUT = 28'h09f7c01;
    wire input_command = (cfg_update[7:0] == 8'h01);
    wire select_resnet = input_command ? (cfg_update[27:0] == RESNET_INPUT) : resnet_program;
    wire [BITWIDTH_LAYER_CNT-1:0] layer_index = input_command ? '0 : cnt_layer;
    wire command_matches = (layer_cfg.command != '0) && (cfg_update[27:0] == layer_cfg.command);

    // Row 0 is selected by the INPUT command, including when the previous image was aborted.
    always_comb begin
        layer_cfg = '0;
        if (select_resnet) begin
            case (layer_index)
                 0: layer_cfg = row(28'h09f7c01, 3'd0, 7'd32, 7'd32, 7'd3, 7'd0); // INPUT
                 1: layer_cfg = row(28'h3c20a50, 3'd3, 7'd32, 7'd32, 7'd3, 7'd16); // CONV_RELU
                 2: layer_cfg = row(28'h3df7c80, 3'd1, 7'd32, 7'd32, 7'd16, 7'd16); // SKIP
                 3: layer_cfg = row(28'h3c20a50, 3'd3, 7'd32, 7'd32, 7'd16, 7'd16); // CONV_RELU
                 4: layer_cfg = row(28'h3c20a70, 3'd3, 7'd32, 7'd32, 7'd16, 7'd16); // RESIDUAL_RELU
                 5: layer_cfg = row(28'h3df7c80, 3'd1, 7'd32, 7'd32, 7'd16, 7'd16); // SKIP
                 6: layer_cfg = row(28'h3c20a50, 3'd3, 7'd32, 7'd32, 7'd16, 7'd16); // CONV_RELU
                 7: layer_cfg = row(28'h3c20a70, 3'd3, 7'd32, 7'd32, 7'd16, 7'd16); // RESIDUAL_RELU
                 8: layer_cfg = row(28'h3df7c80, 3'd1, 7'd32, 7'd32, 7'd16, 7'd16); // SKIP
                 9: layer_cfg = row(28'h3c20a50, 3'd3, 7'd32, 7'd32, 7'd16, 7'd16); // CONV_RELU
                10: layer_cfg = row(28'h3c20a70, 3'd3, 7'd32, 7'd32, 7'd16, 7'd16); // RESIDUAL_RELU
                11: layer_cfg = row(28'h7c001c0, 3'd1, 7'd32, 7'd32, 7'd16, 7'd32); // SKIP_CONV
                12: layer_cfg = row(28'h7c20b50, 3'd3, 7'd32, 7'd32, 7'd16, 7'd32); // CONV_RELU
                13: layer_cfg = row(28'h7c20a70, 3'd3, 7'd16, 7'd16, 7'd32, 7'd32); // RESIDUAL_RELU
                14: layer_cfg = row(28'h7cf3c80, 3'd1, 7'd16, 7'd16, 7'd32, 7'd32); // SKIP
                15: layer_cfg = row(28'h7c20a50, 3'd3, 7'd16, 7'd16, 7'd32, 7'd32); // CONV_RELU
                16: layer_cfg = row(28'h7c20a70, 3'd3, 7'd16, 7'd16, 7'd32, 7'd32); // RESIDUAL_RELU
                17: layer_cfg = row(28'h7cf3c80, 3'd1, 7'd16, 7'd16, 7'd32, 7'd32); // SKIP
                18: layer_cfg = row(28'h7c20a50, 3'd3, 7'd16, 7'd16, 7'd32, 7'd32); // CONV_RELU
                19: layer_cfg = row(28'h7c20a70, 3'd3, 7'd16, 7'd16, 7'd32, 7'd32); // RESIDUAL_RELU
                20: layer_cfg = row(28'hfc001c0, 3'd1, 7'd16, 7'd16, 7'd32, 7'd64); // SKIP_CONV
                21: layer_cfg = row(28'hfc20b50, 3'd3, 7'd16, 7'd16, 7'd32, 7'd64); // CONV_RELU
                22: layer_cfg = row(28'hfc20a70, 3'd3, 7'd8, 7'd8, 7'd64, 7'd64); // RESIDUAL_RELU
                23: layer_cfg = row(28'hfc71c80, 3'd1, 7'd8, 7'd8, 7'd64, 7'd64); // SKIP
                24: layer_cfg = row(28'hfc20a50, 3'd3, 7'd8, 7'd8, 7'd64, 7'd64); // CONV_RELU
                25: layer_cfg = row(28'hfc20a70, 3'd3, 7'd8, 7'd8, 7'd64, 7'd64); // RESIDUAL_RELU
                26: layer_cfg = row(28'hfc71c80, 3'd1, 7'd8, 7'd8, 7'd64, 7'd64); // SKIP
                27: layer_cfg = row(28'hfc20a50, 3'd3, 7'd8, 7'd8, 7'd64, 7'd64); // CONV_RELU
                28: layer_cfg = row(28'hfc20a74, 3'd3, 7'd8, 7'd8, 7'd64, 7'd64); // RESIDUAL_GAP
                29: layer_cfg = row(28'h2400042, 3'd1, 7'd1, 7'd1, 7'd64, 7'd10); // FC_OUT
                default: layer_cfg = '0;
            endcase
        end else begin
            case (layer_index)
                 0: layer_cfg = row(28'h0871c01, 3'd0, 7'd8, 7'd8, 7'd3, 7'd0); // INPUT
                 1: layer_cfg = row(28'h0c001c0, 3'd1, 7'd8, 7'd8, 7'd3, 7'd4); // SKIP_CONV
                 2: layer_cfg = row(28'h0c20b50, 3'd3, 7'd8, 7'd8, 7'd3, 7'd4); // CONV_RELU
                 3: layer_cfg = row(28'h0c20a74, 3'd3, 7'd4, 7'd4, 7'd4, 7'd4); // RESIDUAL_GAP
                 4: layer_cfg = row(28'h0800042, 3'd1, 7'd1, 7'd1, 7'd4, 7'd3); // FC_OUT
                default: layer_cfg = '0;
            endcase
        end
    end

    // 일치한 행의 크기와 반복 한계만 저장한다. Toy와 ResNet 중 어느 표를 쓸지는 INPUT에서 결정한다.
    always_ff @(posedge clk) begin
        if (!nrst) begin
            {size_kernel, input_width, input_height, input_channel, output_channel} <= '0;
            lim <= limits(0,0,0,0,0,0,0);
            resnet_program <= 1'b0;
        end else if (state_now == STATE_DECODE && command_matches) begin
            lim <= layer_cfg.lim;
            size_kernel <= BITWIDTH_SIZE'(layer_cfg.kernel_size);
            input_width <= layer_cfg.width;
            input_height <= layer_cfg.height;
            input_channel <= layer_cfg.cin;
            output_channel <= layer_cfg.cout;
            if (input_command) resnet_program <= select_resnet;
        end
    end

    assign cfg_response_out = resp_state;
    
    assign cfg_transition = (~cfg_enable_past) & cfg_enable;
        // --------------------------------

    wire padding, stride, is_skip, output_enable;   // 2차: 선언 추가
    assign padding          = cfg_update[9];          //padding
    assign stride           = cfg_update[8];          //stride
    assign is_skip          = cfg_update[7];          //is_skip
    assign mac_enable       = cfg_update[6];          //core_enable : MAC
    assign residual_enable  = cfg_update[5];          //core_enable : Residual
    assign relu_enable      = cfg_update[4];          //core_enable : ReLU
    assign pooling_enable   = cfg_update[3];          //core_enable : Pooling
    assign gap_enable       = cfg_update[2];          //core_enable : GAP
    assign output_enable    = cfg_update[1];          //output_enable       

        //state_now[0] : STATE_IDLE
        //state_now[1] : STATE_DECODE
        //state_now[2] : STATE_IN_FEATURE
        //state_now[3] : STATE_IN_PARAM
        //state_now[4] : STATE_RUN
        //state_now[5] : STATE_DRAIN
        //state_now[6] : STATE_OUTPUT
        //state_now[7] : STATE_ERROR
    assign dma_feature_ready    =  (state_now == STATE_IN_FEATURE);
    assign dma_kernel_ready     =  !kernel_done && (state_now == STATE_IN_PARAM);
    assign dma_bias_ready       =  !bias_done && (state_now == STATE_IN_PARAM);
    assign end_of_file          = output_end;


    always_ff @(posedge clk) begin
        if(!nrst) begin
            cfg_enable_past <= 1'b0;
       end
        else begin
            cfg_enable_past <= cfg_enable;
        end
    end

    // 2차: 출력 크기. OW = ((W + 2·pad − K) >> (stride−1)) + 1
    wire [BITWIDTH_SIZE-1:0] output_width = lim.ow, output_height = lim.oh;
    assign mac_iteration = (layer_state == MAC_SKIP) ? 1 : lim.mac_n;
    assign pooling_iteration = '0;
    assign gap_iteration = lim.pixels;
    assign feature_last_index = lim.f_last;
    assign kernel_last_index = lim.k_last;
    assign bias_last_index = output_channel != 0 ? output_channel-1'b1 : '0;
    wire [BITWIDTH_CNT-1:0] result_count = gap_enable ? BITWIDTH_CNT'(output_channel) : lim.results;
    assign result_last_index = result_count - 1'b1;


    // 명령 완료: 입력은 마지막 워드 수신, 중간 연산은 결과 저장 완료, 출력 명령은 마지막 DMA 전송 수락을 기준으로 삼는다.
    // 2차: 명령 하나가 DONE으로 끝나는 클럭
    wire dma_feature_hk = dma_feature_valid & dma_feature_ready;
    assign feature_end   = state_now[2] & dma_feature_hk & dma_feature_last & (cnt_feature == feature_last_index);
    assign drain_end     = state_now[5] & (cnt_output == result_count);
    assign dma_result_last_hk = state_now[6] & dma_result_valid & dma_result_ready & dma_result_last;
    assign cmd_done      = feature_end | (drain_end & ~output_enable) | dma_result_last_hk;

    // 새 INPUT을 해석하거나 최종 결과를 전송하면 순번을 초기화한다. end_of_file은 최종 전송 다음 클럭에만 올라간다.
    always_ff @(posedge clk) begin
        if (!nrst) begin
            cnt_layer <= '0;
            output_end <= 1'b0;
        end else begin
            output_end <= dma_result_last_hk;
            if ((state_now == STATE_DECODE && input_command) || dma_result_last_hk)
                cnt_layer <= '0;
            else if (cmd_done)
                cnt_layer <= cnt_layer + 1'b1;
        end
    end

    always_comb begin
        case(cfg_update[7:0])        // {skip, mac, residual, relu, pool, gap, output, input}
            8'h00   : decoded_command = MAC_IDLE;
            8'h01   : decoded_command = MAC_INPUT;
            8'h40   : decoded_command = MAC_CONV;
            8'h42   : decoded_command = MAC_FC_OUT;
            8'h50   : decoded_command = MAC_CONV_RELU;
            8'h70   : decoded_command = MAC_CONV_REDSIDUAL_RELU;
            8'h74   : decoded_command = MAC_CONV_REDSIDUAL_RELU_GAP;
            8'h80   : decoded_command = MAC_SKIP;
            8'hC0   : decoded_command = MAC_SKIP_CONV;
            default : decoded_command = MAC_IDLE;
        endcase
    end


    // 2차: 결과 송신 (OUTPUT). FB[~fmem_active_bank]의 0..result_last_index를 보낸다.
    //      BRAM은 주소 다음 클럭에 데이터가 나오므로 한 단어마다 "주소 1클럭 + valid 1클럭".
    //      ready가 0인 동안 주소가 그대로라 data·valid·last도 그대로다.
    reg dma_result_loaded;
    assign dma_result_valid = state_now[6] & dma_result_loaded;
    assign dma_result_last  = dma_result_valid & (cnt_result == result_last_index);

    always_ff @(posedge clk) begin
        if(!nrst) begin
            cnt_result <= {BITWIDTH_CNT{1'b0}};
            dma_result_loaded <= 1'b0;
        end
        else begin
            if(~state_now[6]) begin
                cnt_result <= {BITWIDTH_CNT{1'b0}};
                dma_result_loaded <= 1'b0;
            end
            else if(dma_result_valid & dma_result_ready) begin
                cnt_result <= cnt_result + 1'b1;
                dma_result_loaded <= 1'b0;
            end
            else begin
                dma_result_loaded <= 1'b1;
            end
        end
    end
    
    
    // 커널과 바이어스는 따로 수신한다. 먼저 끝난 쪽의 ready를 내리고, 수락한 워드의 last 위치가 틀리면 오류로 처리한다.
    wire dma_kernel_hk = dma_kernel_valid && dma_kernel_ready;
    wire dma_bias_hk   = dma_bias_valid && dma_bias_ready;
    wire kernel_last_word = cnt_kernel == kernel_last_index;
    wire bias_last_word   = cnt_bias == bias_last_index;
    wire parameter_error = (dma_kernel_hk && dma_kernel_last != kernel_last_word) ||
                           (dma_bias_hk && dma_bias_last != bias_last_word);

    always_ff @(posedge clk) begin
        if (!nrst) begin
            {cnt_feature, cnt_kernel, cnt_bias} <= '0;
            {kernel_done, bias_done} <= '0;
        end else if (state_now == STATE_DECODE) begin
            {cnt_feature, cnt_kernel, cnt_bias} <= '0;
            {kernel_done, bias_done} <= '0;
        end else begin
            if (dma_feature_hk) cnt_feature <= cnt_feature + 1'b1;
            if (dma_kernel_hk) begin
                cnt_kernel <= cnt_kernel + 1'b1;
                kernel_done <= dma_kernel_last && kernel_last_word;
            end
            if (dma_bias_hk) begin
                cnt_bias <= cnt_bias + 1'b1;
                bias_done <= dma_bias_last && bias_last_word;
            end
        end
    end

    // --------------------------------
    // 2차: core feed (RUN). oc → oy → ox → ic → ky → kx 순서로 한 클럭에 MAC 항 하나.
    //      oc가 가장 바깥인 이유: GAP은 연달아 들어온 gap_iteration개를 평균한다.
    //      residual 명령이면 마지막 항 다음 클럭에 RB 값(shortcut)을 하나 더 넣는다.
    // --------------------------------
    reg  [BITWIDTH_SIZE-1:0] addr_cout, addr_out_row, addr_out_col, addr_cin, addr_krow, addr_kcol;
    wire [BRAM_KERNEL_CAPACITY-1:0] kernel_tap_offset = counter_iteration_mac[((BRAM_KERNEL_CAPACITY < BITWIDTH_MAC_ITERATION) ? BRAM_KERNEL_CAPACITY : BITWIDTH_MAC_ITERATION)-1:0];
    wire [BRAM_KERNEL_CAPACITY-1:0] kernel_channel_step = mac_iteration[((BRAM_KERNEL_CAPACITY < BITWIDTH_MAC_ITERATION) ? BRAM_KERNEL_CAPACITY : BITWIDTH_MAC_ITERATION)-1:0];
    reg  [BRAM_KERNEL_CAPACITY-1:0] kmem_base_addr;                   // addr_cout * mac_iteration
    reg           issue_shortcut, feed_done;
    wire copy_feature = layer_state == MAC_SKIP;
    wire [BITWIDTH_SIZE-1:0] loop_input_channel = copy_feature ? BITWIDTH_SIZE'(1) : input_channel;
    wire [BITWIDTH_SIZE-1:0] addr_feature_channel = copy_feature ? addr_cout : addr_cin;
    wire use_residual     = mac_enable & residual_enable;
    wire tap_last         = (addr_kcol == size_kernel - 1'b1) && (addr_krow == size_kernel - 1'b1) && (addr_cin == loop_input_channel - 1'b1);
    wire last_output_point         = (addr_out_col == output_width - 1'b1) && (addr_out_row == output_height - 1'b1) && (addr_cout == output_channel - 1'b1);
    wire slot_ends_output = use_residual ? issue_shortcut : tap_last;
    wire core_issue            = state_now[4] & ~feed_done;
    assign run_end        = core_issue & last_output_point & slot_ends_output;

    // 주소 생성 3단: 입력 좌표를 구하고, 행·열을 픽셀 번호로 바꾼 뒤 채널 수를 곱한다. 지연된 채널 번호를 더하면 HWC 주소가 된다.
    // 입력 좌표 (padding이면 -1이 될 수 있어 signed)
    // Three address stages; all BRAM ports and their valid/pad/shortcut tags travel together.
    localparam integer A = BRAM_FEATRE_CAPACITY;
    reg signed [BITWIDTH_SIZE+2:0] frow, fcol;
    reg [A-1:0] pixel, scaled, residual_ptr;
    reg [BITWIDTH_SIZE-1:0] ch1,ch2,ch3;
    reg [2:0] vpipe, spipe;
    reg bad2,bad3;
    reg [BRAM_KERNEL_CAPACITY-1:0] k1,k2,k3;
    reg [BRAM_BIAS_CAPACITY-1:0] b1,b2,b3;
    reg [A-1:0] r1,r2,r3;
    wire last_xy = (addr_out_col == output_width-1'b1) && (addr_out_row == output_height-1'b1);
    always_ff @(posedge clk) begin
        frow <= (addr_out_row << stride) + addr_krow - padding;
        fcol <= (addr_out_col << stride) + addr_kcol - padding;
        // LUT widths are powers of two: concatenation by shift/OR, only used in bounds.
        pixel <= (A'(frow) << lim.log_w) | A'(fcol);
        scaled <= (pixel << lim.shift_ci) + (input_channel == 3 ? pixel : '0);
        bad2 <= frow < 0 || fcol < 0 || frow >= $signed({3'b0,input_height}) || fcol >= $signed({3'b0,input_width});
        bad3 <= bad2;
        ch1 <= addr_feature_channel; ch2 <= ch1; ch3 <= ch2;
        k1 <= kmem_base_addr + kernel_tap_offset; k2 <= k1; k3 <= k2;
        b1 <= addr_cout; b2 <= b1; b3 <= b2;
        r1 <= residual_ptr; r2 <= r1; r3 <= r2;
    end
    // 메타 지연: 유효 여부와 shortcut 표시는 주소와 함께 3단을 지난다. 범위 밖 표시는 좌표 검사 뒤 같은 단계에 맞춘다.
    always_ff @(posedge clk) begin
        if(!nrst) begin
            vpipe <= '0; spipe <= '0; residual_ptr <= '0;
        end else begin
            vpipe <= {vpipe[1:0],core_issue}; spipe <= {spipe[1:0],issue_shortcut};
            if (!state_now[4]) residual_ptr <= '0;
            else if (core_issue && slot_ends_output)
                residual_ptr <= last_xy ? A'(addr_cout)+1'b1 : residual_ptr + A'(output_channel);
        end
    end
    wire tap_in_bounds = !bad3;
    wire [A-1:0] core_in_f_addr = scaled + A'(ch3);
    wire [A-1:0] core_in_r_addr = r3;

    always_ff @(posedge clk) begin
        if(!nrst) begin
            {addr_cout, addr_out_row, addr_out_col, addr_cin, addr_krow, addr_kcol} <= '0;
            counter_iteration_mac <= {BITWIDTH_MAC_ITERATION{1'b0}};
            kmem_base_addr    <= '0;
            issue_shortcut    <= 1'b0;
            feed_done <= 1'b0;
            in_enable <= 1'b0;
            feed_pad  <= 1'b0;
            feed_skip <= 1'b0;
        end
        else begin
            // 동기 BRAM이 데이터를 내는 에지에 제어 표시도 한 번 더 등록해 같은 항의 in_enable·feed_pad·feed_skip을 맞춘다.
            in_enable <= vpipe[2];
            feed_pad  <= vpipe[2] & ~spipe[2] & bad3;
            feed_skip <= vpipe[2] & spipe[2];

            if(~state_now[4]) begin
                {addr_cout, addr_out_row, addr_out_col, addr_cin, addr_krow, addr_kcol} <= '0;
                counter_iteration_mac <= {BITWIDTH_MAC_ITERATION{1'b0}};
                kmem_base_addr    <= '0;
                issue_shortcut    <= 1'b0;
                feed_done <= 1'b0;
            end
            else if(core_issue) begin
                if(~slot_ends_output) begin
                    if(tap_last) begin
                        issue_shortcut <= 1'b1;                      // 다음 칸은 shortcut
                    end
                    else begin
                        counter_iteration_mac <= counter_iteration_mac + 1'b1;
                        if(addr_kcol != size_kernel - 1'b1) addr_kcol <= addr_kcol + 1'b1;
                        else begin
                            addr_kcol <= '0;
                            if(addr_krow != size_kernel - 1'b1) addr_krow <= addr_krow + 1'b1;
                            else begin
                                addr_krow <= '0;
                                addr_cin <= addr_cin + 1'b1;
                            end
                        end
                    end
                end
                else begin                                   // 다음 출력
                    {addr_cin, addr_krow, addr_kcol} <= '0;
                    counter_iteration_mac <= {BITWIDTH_MAC_ITERATION{1'b0}};
                    issue_shortcut <= 1'b0;
                    if(last_output_point) feed_done <= 1'b1;
                    else if(addr_out_col != output_width - 1'b1) addr_out_col <= addr_out_col + 1'b1;
                    else begin
                        addr_out_col <= '0;
                        if(addr_out_row != output_height - 1'b1) addr_out_row <= addr_out_row + 1'b1;
                        else begin
                            addr_out_row   <= '0;
                            addr_cout   <= addr_cout + 1'b1;
                            kmem_base_addr <= kmem_base_addr + kernel_channel_step;
                        end
                    end
                end
            end
        end
    end

    // --------------------------------
    // 2차: 결과 쓰기 (RUN·DRAIN). core out_enable마다 feed와 같은 순서로 좌표를 올린다.
    // --------------------------------
    // 결과 저장: 채널 하나의 픽셀들이 연달아 나오므로 HWC 버퍼에서는 채널 수만큼 건너뛴다. GAP 결과는 채널당 한 워드씩 붙여 쓴다.
    reg  [BITWIDTH_SIZE-1:0] addr_wr_cout, addr_wr_row, addr_wr_col;
    wire core_result_write = out_enable & (state_now[4] | state_now[5]);
    reg [A-1:0] write_ptr;
    wire [A-1:0] core_out_addr = gap_enable ? A'(cnt_output) : write_ptr;

    always_ff @(posedge clk) begin
        if(!nrst) begin
            {addr_wr_cout, addr_wr_row, addr_wr_col, write_ptr} <= '0;
            cnt_output <= {BITWIDTH_CNT{1'b0}};
        end
        else begin
            if(state_now[1]) begin
                {addr_wr_cout, addr_wr_row, addr_wr_col, write_ptr} <= '0;
                cnt_output <= {BITWIDTH_CNT{1'b0}};
            end
            else if(core_result_write) begin
                cnt_output <= cnt_output + 1'b1;
                write_ptr <= (addr_wr_col == output_width-1'b1 && addr_wr_row == output_height-1'b1)
                           ? A'(addr_wr_cout)+1'b1 : write_ptr + A'(output_channel);
                if(addr_wr_col != output_width - 1'b1) addr_wr_col <= addr_wr_col + 1'b1;
                else begin
                    addr_wr_col <= '0;
                    if(addr_wr_row != output_height - 1'b1) addr_wr_row <= addr_wr_row + 1'b1;
                    else begin
                        addr_wr_row <= '0;
                        addr_wr_cout <= addr_wr_cout + 1'b1;
                    end
                end
            end
        end
    end

    // --------------------------------
    // 2차: buffer 포트
    // --------------------------------
    // FB 교대: 첫 입력은 FB0에 쓰고, 일반 연산은 현재 FB에서 읽어 반대 FB에 쓴다. skip 결과는 FB 대신 RB에 남긴다.
    assign fmem_wr_en   = (state_now[2] & dma_feature_hk) | (core_result_write & ~is_skip);
    assign fmem_wr_bank = state_now[2] ? 1'b0 : ~fmem_active_bank;
    assign fmem_wr_dma  = state_now[2];
    assign fmem_wr_addr = state_now[2] ? BRAM_FEATRE_CAPACITY'(cnt_feature) : BRAM_FEATRE_CAPACITY'(core_out_addr);
    assign fmem_rd_bank = state_now[6] ? ~fmem_active_bank : fmem_active_bank;
    assign fmem_rd_addr = state_now[6] ? BRAM_FEATRE_CAPACITY'(cnt_result) :
                          (tap_in_bounds ? BRAM_FEATRE_CAPACITY'(core_in_f_addr) : '0);

    assign kmem_wr_en   = dma_kernel_valid & dma_kernel_ready;
    assign kmem_wr_addr = BRAM_KERNEL_CAPACITY'(cnt_kernel);
    assign kmem_rd_addr = k3;

    assign bmem_wr_en   = dma_bias_valid & dma_bias_ready;
    assign bmem_wr_addr = BRAM_BIAS_CAPACITY'(cnt_bias);
    assign bmem_rd_addr = b3;

    assign rmem_wr_en   = core_result_write & is_skip;
    assign rmem_wr_addr = BRAM_FEATRE_CAPACITY'(core_out_addr);
    assign rmem_rd_addr = BRAM_FEATRE_CAPACITY'(core_in_r_addr);

    // --------------------------------
    // FSM
    // -------------------------------



    //0. CPU -> Memory : weight.bin / image file
    //0. CPU : read weight from Memory

    //1. command write - AXI-Lite : Controller read command(32bit)
    //2. data transfer - DMA start -> waiting for end
        //2-1 : CPU -> AXI-Lite -> DMA start
        //2-2 : feature DMA(3,072 input FEATURE) -> Feature Buffer(Block RAM #0)
        //2-3 : check status - DMA Done or Error
    //3. data transfer - DMA start -> waiting for end
        //3-1 : CPU -> AXI-Lite -> DMA Start
        //3-2 : Kernel DMA(2^16) -> Kernal Block RAM(Buffer)
        //3-3 : check status - DMA Done or Error
    //4. MAC Run -> Kernel, Bias, Feature input to MAC -> Output to Feature Buffer #1
        //4-1 : Kernel & Bias & input select(Mux : Feature Block #0 or Resdual or 0) to MAC 
        //4-2 : MAC Result to Feature #1
    //5. Residual Selected
        //5-a : Skip connection - Feature block to Residual Buffer
        //5-b : Skip Conv.(1 x 1 Conv.) - Kernel & Bias & input to MAC -> Output to Residual Buffer
    //6. Residual Add(Conv + Res + ReLU)
        //6-1 : Kernel & Bias & Feature input & Residual Input to MAC -> Output to Feature Buffer #1
    //7. check status - Done or error
    //8. output state
        //8-1 : Kernel & Bias & Feature input to MAC
        //8-2 : output flag -> DMA -> save to Memory
        //8-3 : CPU read form DDR Memory

    //3. check status - Done or Error

    //Memory     C file control  controller
    //DDR(on PS) <-> AXI DMA <-> BRAM Buffer


    // CPU 상태 응답: 내부 FSM이 IDLE로 돌아가도 DONE이나 오류 코드는 남아 있어 CPU가 다음 명령 전에 읽을 수 있다.
    always_ff @(posedge clk) begin
        if(!nrst) begin
            resp_state <= RESP_IDLE;
        end
        else begin
            case (state_now)
                STATE_IDLE : begin        //read from AXI AW/W
                    if(cfg_transition & cfg_enable) begin
                        resp_state <= RESP_IDLE;
                    end
                    else begin
                        resp_state <= resp_state;
                    end
                end
                STATE_DECODE : begin
                    if (!command_matches) begin
                        resp_state <= RESP_DECODE_ERROR;
                    end else if (decoded_command == MAC_SKIP) begin
                        resp_state <= RESP_RUN;
                    end else if (decoded_command != MAC_IDLE) begin
                        resp_state <= RESP_INPUT;
                    end
                    else if(decoded_command == MAC_IDLE) begin   // 2차: 지원하지 않는 명령
                        resp_state <= RESP_DECODE_ERROR;
                    end
                    else begin
                        resp_state <= resp_state;
                    end
                end
                STATE_IN_FEATURE : begin
                    if(dma_feature_valid) begin
                        if(dma_feature_ready) begin
                            if(dma_feature_last) begin
                                if(cnt_feature == feature_last_index) begin
                                    resp_state <= RESP_DONE;
                                end
                                else begin
                                    resp_state <= RESP_INPUT_ERROR;
                                end
                            end
                            else begin
                                if(cnt_feature == feature_last_index) begin
                                    resp_state <= RESP_INPUT_ERROR;
                                end
                                else begin
                                end
                            end
                        end
                    end
                    else begin
                        resp_state <= resp_state;
                    end
                end
                STATE_IN_PARAM : begin
                    if (parameter_error) resp_state <= RESP_INPUT_ERROR;
                    else if(kernel_done & bias_done) begin
                        resp_state <= RESP_RUN;                // 2차: RESP_OUTPUT → RESP_RUN (다음 상태가 RUN)
                    end
                    else begin
                        resp_state <= resp_state;
                    end
                end
                STATE_DRAIN: begin                             // 2차
                    if(drain_end) begin
                        resp_state <= output_enable ? RESP_OUTPUT : RESP_DONE;
                    end
                end
                STATE_OUTPUT: begin                            // 2차
                    if(dma_result_last_hk) begin
                        resp_state <= RESP_DONE;
                    end
                end
                default : begin

                end
            endcase
        end                                                    // 2차: 빠진 end
    end

    //cfg_update[7:0] {skip, mac, residual, relu, pool, gap, output, input}
    //STATE: decode(8'h00) : MAC_IDLE;                       //disbled
    //STATE: decode(8'h01) : MAC_INPUT;                      //input enable
    //STATE: decode(8'h40) : MAC_CONV;                       //mac_enable
    //STATE: decode(8'h42) : MAC_FC_OUT;                     //mac_enable, output_enable
    //STATE: decode(8'h50) : MAC_CONV_RELU;                  //mac_enable, ReLU enable
    //STATE: decode(8'h70) : MAC_CONV_REDSIDUAL_RELU;        //mac_enable, residual_enable, ReLU enable
    //STATE: decode(8'h74) : MAC_CONV_REDSIDUAL_RELU_GAP;    //mac_enable, residual_enable, ReLU enable, GAP enable
    //STATE: decode(8'h80) : MAC_SKIP;                       //is_skip
    //STATE: decode(8'hC0) : MAC_SKIP_CONV;                  //mac_enable, is_skip


    // 명령 상태 전이: IDLE에서만 쓰기 펄스의 상승 에지를 받는다. DECODE에서 INPUT은 feature 수신, 단순 SKIP은 RUN, 나머지 지원 연산은 파라미터 수신으로 간다.
    always_ff @(posedge clk) begin
        if(!nrst) begin
            state_now <= STATE_IDLE;
            layer_state <= MAC_IDLE;
            cfg_update <= {CONFIG_BITWIDTH{1'b0}};             // 2차: reset 추가
            fmem_active_bank <= 1'b0;
        end
        else begin
            case (state_now)
                STATE_IDLE : begin        //read from AXI AW/W
                    if(cfg_transition & cfg_enable) begin
                        state_now <= STATE_DECODE;
                        cfg_update <= cfg;
                    end
                    else begin
                        state_now <= STATE_IDLE;
                    end
                end
                STATE_DECODE : begin
                    layer_state <= decoded_command;
                    if (!command_matches) state_now <= STATE_ERROR;
                    else case(decoded_command)
                        MAC_INPUT: begin
                            state_now <= STATE_IN_FEATURE;
                            fmem_active_bank <= 1'b0;                       // 2차: 첫 feature는 FB0
                        end
                        MAC_CONV: begin
                            state_now <= STATE_IN_PARAM;
                        end
                        MAC_FC_OUT: begin
                            state_now <= STATE_IN_PARAM;
                        end
                        MAC_CONV_RELU: begin
                            state_now <= STATE_IN_PARAM;
                        end
                        MAC_CONV_REDSIDUAL_RELU: begin
                            state_now <= STATE_IN_PARAM;
                        end
                        MAC_CONV_REDSIDUAL_RELU_GAP: begin
                            state_now <= STATE_IN_PARAM;
                        end
                        MAC_SKIP: begin
                            state_now <= STATE_RUN;
                        end
                        MAC_SKIP_CONV: begin
                            state_now <= STATE_IN_PARAM;
                        end
                        default: begin
                            state_now <= STATE_ERROR;          // 2차: DECODE에 계속 머물던 것을 ERROR로
                        end
                    endcase
                end
                STATE_IN_FEATURE : begin
                    if(dma_feature_valid & dma_feature_ready) begin
                        if(dma_feature_last) begin
                            if(cnt_feature == feature_last_index) begin
                                state_now <= STATE_IDLE;
                            end
                            else begin
                                state_now <= STATE_ERROR;
                            end
                        end
                        else begin
                            if(cnt_feature == feature_last_index) begin
                                state_now <= STATE_ERROR;
                            end
                            else begin
                                state_now <= STATE_IN_FEATURE;
                            end
                        end
                    end
                    else begin
                        state_now <= STATE_IN_FEATURE;
                    end
                end
                STATE_IN_PARAM : begin
                    if (parameter_error) state_now <= STATE_ERROR;
                    else if(kernel_done & bias_done) begin
                        state_now <= STATE_RUN;
                    end
                    else begin
                        state_now <= STATE_IN_PARAM;
                    end
                end
                // 2차: RUN → OUTPUT(첫 out_enable) → DRAIN(~in_enable) 대신
                //      RUN(마지막 core 입력까지) → DRAIN(마지막 결과 쓰기까지) → OUTPUT(DMA 송신) / IDLE.
                //      첫 out_enable은 core 입력을 아직 넣는 도중에 나온다.
                STATE_RUN: begin
                    if(run_end) begin
                        state_now <= STATE_DRAIN;
                    end
                    else begin
                        state_now <= STATE_RUN;
                    end
                end
                // 결과 대기: 마지막 입력 주소를 낸 뒤에도 결과가 남는다. 전부 저장한 뒤 출력 명령은 DMA로, 중간 명령은 IDLE로 간다.
                STATE_DRAIN: begin
                    if(drain_end) begin
                        if(output_enable) begin
                            state_now <= STATE_OUTPUT;
                        end
                        else begin
                            state_now <= STATE_IDLE;
                            // 중간 연산이 메인 결과를 남겼을 때만 FB를 교대한다. RB에만 쓴 skip은 기존 입력 FB를 보존한다.
                            if(~is_skip) fmem_active_bank <= ~fmem_active_bank;          // 메인 결과가 다음 명령의 입력
                        end
                    end
                    else begin
                        state_now <= STATE_DRAIN;
                    end
                end
                // 출력 대기: 마지막 워드라도 valid와 ready가 함께 올라야 전송이 끝나고 새 명령을 받을 수 있다.
                STATE_OUTPUT: begin
                    if(dma_result_last_hk) begin
                        state_now <= STATE_IDLE;
                    end
                    else begin
                        state_now <= STATE_OUTPUT;
                    end
                end
                STATE_ERROR: begin
                    state_now <= STATE_IDLE;                   // 2차: 응답(ERROR)은 resp_state에 남는다
                end
                default : state_now <= STATE_IDLE;
            endcase
        end                                                    // 2차: 빠진 end
    end

endmodule
