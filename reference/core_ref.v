`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: core_ref
// Description: Packed datapath (conv_top structure) behind the original core_ref ports.
//              The port and parameter list is the same as the reference core_ref.v.
//              MAC (+bias) -> residual_ref -> ReLU -> MAXPOOL or GAP
//                * mac_ref      : my mac_ref (window_counter_ref / multiplier / accumulator)
//                * residual_ref : my residual_ref
//                * relu_ref     : my relu_ref
//                * pooling_packed_ref (reference shell) -> pooling_unit_ref
//                      -> pooling_ref : my MAXPOOL (maxpool ports)
//                      -> gap_ref     : my GAP     (avgpool ports, floor)
//                * conv_valid_dcd_ref        : valid chain (disabled block = 1 clk)
//                * residual_data_capture_ref : shortcut FIFO (push at the last MAC
//                                          input, pop at MAC valid_out)
//              enable inputs are registered (1 clk) before use.
//              MAC : FRAC_W = 10 (reference INPUT_FRAC_BITS), ACC_W = 34 (default).
//              PIPELINE_BOUNDARIES is kept for port compatibility (not used).
// Revision 0.07 - my pooling_ref / gap_ref inside pooling_unit_ref (header only, body unchanged)
// Revision 0.06 - my relu_ref instead of ReLU_packed
// Revision 0.05 - window counters clear on a gap_ref (same as mac_accumulate)
// Revision 0.03 - conv_top body in the core_ref shell
//////////////////////////////////////////////////////////////////////////////////

module core_ref #(
    // Bitwidth
    parameter integer BITWIDTH                   = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    // Parallelism
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1,
    parameter integer PIPELINE_BOUNDARIES        = 1
)(
    input  wire                                  clk,
    input  wire                                  nrst,

    // Configuration
    input  wire                                  mac_enable,
    input  wire [BITWIDTH_MAC_ITERATION-1:0]      mac_iteration,
    input  wire                                  residual_enable,
    input  wire                                  relu_enable,
    input  wire                                  pooling_enable,
    input  wire [BITWIDTH_POOLING_ITERATION-1:0]  pooling_iteration,
    input  wire                                  gap_enable,
    input  wire [BITWIDTH_GAP_ITERATION-1:0]      gap_iteration,

    // Input stream
    input  wire                                  in_enable,
    input  wire        [BITWIDTH-1:0]             in_data,
    input  wire        [BITWIDTH-1:0]             kernel_data,
    input  wire        [BITWIDTH-1:0]             bias_data,

    // Output stream
    output wire                                   out_enable,
    output wire         [BITWIDTH-1:0]             out_data,

    // Supply the shortcut with the last MAC tap.
    input  wire         [BITWIDTH-1:0]             residual_data
);

    
    localparam integer FRAC_W = 10;       // INPUT_FRAC_BITS = 10
    localparam integer WORD_W = BITWIDTH;

    //=======================================================================
    // data
    //=======================================================================
    wire [PARALLEL_PC*WORD_W-1:0] mac_out;
    wire [PARALLEL_PC*WORD_W-1:0] ReLU_out;
    wire [PARALLEL_PC*WORD_W-1:0] residual_out;
    wire [WORD_W-1:0]             pooling_out;
    wire [PARALLEL_PC*WORD_W-1:0] residual_skip;      // MAC 결과와 정렬된 residual_ref (packed)
    wire                          residual_overflow;  // 디버그용 (FIFO 넘침, sticky)


    //=======================================================================
    // valid
    //=======================================================================
    // 모듈 -> 디코더 (lane 별)
    wire [PARALLEL_PC-1:0] valid_out_mac;
    wire [PARALLEL_PC-1:0] valid_out_relu;
    wire [PARALLEL_PC-1:0] valid_out_residual;
    wire                   valid_out_pooling;

    // 디코더 -> 모듈
    wire mac_valid_in;
    wire relu_valid_in;
    wire residual_valid_in;
    wire pooling_valid_in;
    wire chain_valid_out;

    //=======================================================================
    // config 레지스터
    //=======================================================================
    reg mac_enable_reg;
    reg relu_enable_reg;
    reg residual_enable_reg;
    reg pooling_enable_reg;
    reg gap_enable_reg;
    
    reg                                   out_enable_r;
    reg  [WORD_W-1:0]                     out_data_r;
    assign out_enable = out_enable_r;
    assign out_data   = out_data_r;

    always @(posedge clk or negedge nrst)
    begin
        if (!nrst)
        begin
            mac_enable_reg          <= 1'b0;
            relu_enable_reg         <= 1'b0;
            residual_enable_reg     <= 1'b0;
            pooling_enable_reg      <= 1'b0;
            gap_enable_reg          <= 1'b0;            
            out_data_r              <= {WORD_W{1'b0}};
            out_enable_r            <= 1'b0;
        end
        else
        begin
            mac_enable_reg      <= mac_enable;
            relu_enable_reg     <= relu_enable;
            residual_enable_reg <= residual_enable;
            pooling_enable_reg  <= pooling_enable;
            gap_enable_reg      <= gap_enable;
            out_data_r          <= pooling_out;
            out_enable_r        <= chain_valid_out;           
        end
    end

    //=======================================================================
    // valid 체인 디코더
    //=======================================================================
    // 꺼진 블록의 valid 를 1클럭 지연하는 레지스터가 dcd 안에 있어 clk / reset 연결
    conv_valid_dcd_ref uut_valid_dcd
    (
        .clk                (clk),
        .nrst               (nrst),

        .mac_enable         (mac_enable_reg),
        .relu_enable        (relu_enable_reg),
        .residual_enable    (residual_enable_reg),
        .pooling_enable     (pooling_enable_reg),
        .gap_enable         (gap_enable_reg),

        .in_valid           (in_enable),

        .mac_valid_out      (valid_out_mac[0]),
        .relu_valid_out     (valid_out_relu[0]),
        .residual_valid_out (valid_out_residual[0]),
        .pooling_valid_out  (valid_out_pooling),

        .mac_valid_in       (mac_valid_in),
        .relu_valid_in      (relu_valid_in),
        .residual_valid_in  (residual_valid_in),
        .pooling_valid_in   (pooling_valid_in),

        .valid_out          (chain_valid_out)
    );

    //=======================================================================
    // residual_ref 정렬 FIFO
    //   push : MAC 윈도우 마지막 입력 클럭의 residual_data
    //   pop  : MAC valid_out 클럭 -> 같은 클럭에 residual_ref 의 data_skip 으로 사용
    //   reset 은 MAC 과 같은 타이밍 (rst_reg_all 에서 1단) 이라 윈도우 카운터가 MAC 과 같이 시작
    //=======================================================================
    residual_data_capture_ref
    #(
        .WORD_W(WORD_W),
        .BITWIDTH_MAC_ITERATION(BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION(BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION(BITWIDTH_GAP_ITERATION),
        .PARALLEL_PC(PARALLEL_PC),
        .PARALLEL_PF(PARALLEL_PF)
    )
    uut_residual_data_capture
    (
        .clk                (clk),
        .nrst               (nrst),
        .mac_enable         (mac_enable_reg),
        .residual_enable    (residual_enable_reg),
        .mac_valid_in       (mac_valid_in),
        .mac_iteration      (mac_iteration),
        .mac_valid_out      (valid_out_mac[0]),
        .residual_data      (residual_data),
        .residual_data_out  (residual_skip),
        .overflow           (residual_overflow)
    );

    //=======================================================================
    // lane: MAC -> residual_ref -> ReLU
    //=======================================================================
    genvar i;
    generate
    for (i = 0; i < PARALLEL_PC; i = i + 1)
    begin : g_lane

        mac_ref
        #(
            .BITWIDTH (WORD_W),
            .ITER_W   (BITWIDTH_MAC_ITERATION),
            .FRAC_W   (FRAC_W)
        )
        uut_mac
        (
            .clk       (clk),
            .rst_n     (nrst),
            .enable    (mac_enable_reg),
            .valid_in  (mac_valid_in),
            .iter      (mac_iteration),
            .fmap_in   (in_data[i*WORD_W +: WORD_W]),
            .weight_in (kernel_data[i*WORD_W +: WORD_W]),
            .bias_in   (bias_data[i*WORD_W +: WORD_W]),
            .valid_out (valid_out_mac[i]),
            .data_out  (mac_out[i*WORD_W +: WORD_W])
        );



        residual_ref
        #(
            .BITWIDTH (WORD_W)
        )
        uut_residual
        (
            .clk       (clk),
            .rst_n     (nrst),
            .enable    (residual_enable_reg),
            .valid_in  (residual_valid_in),
            .data_in   (mac_out[i*WORD_W +: WORD_W]),
            .data_skip (residual_skip[i*WORD_W +: WORD_W]),
            .valid_out (valid_out_residual[i]),
            .data_out  (residual_out[i*WORD_W +: WORD_W])
        );

        relu_ref
        #(
            .WORD_W (WORD_W)
        )
        uut_ReLU
        (
            .clk       (clk),
            .rst_n     (nrst),
            .enable    (relu_enable_reg),
            .valid_in  (relu_valid_in),
            .data_in   (residual_out[i*WORD_W +: WORD_W]),
            .valid_out (valid_out_relu[i]),
            .data_out  (ReLU_out[i*WORD_W +: WORD_W])
        );
    end
    endgenerate

    //=======================================================================
    // pooling_ref (lane 0)
    //=======================================================================
    pooling_packed_ref
    #(
        .WORD_W       (WORD_W),
        .ACC_W        (WORD_W*2+1),
        .MAX_ITER_CNT (BITWIDTH_POOLING_ITERATION),
        .AVG_ITER_CNT (BITWIDTH_GAP_ITERATION)
    )
    uut_pooling
    (
        .clk        (clk),
        .rst_n      (nrst),
        .enable_avg (gap_enable_reg),
        .enable_max (pooling_enable_reg),
        .valid_in   (pooling_valid_in),
        .max_iter   (pooling_iteration),
        .avg_iter   (gap_iteration),
        .data_in    (ReLU_out[WORD_W-1:0]),
        .valid_out  (valid_out_pooling),
        .data_out   (pooling_out)
    );

endmodule
