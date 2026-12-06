`timescale 1ns / 1ps


module conv_top
#(
    parameter integer WORD_W = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    // parallelism
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1
)
(
    input  wire                                  clk,
    input  wire                                  nrst,

    // config
    input  wire                                  mac_enable,
    input  wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,
    input  wire                                  residual_enable,
    input  wire                                  relu_enable,
    input  wire                                  pooling_enable,
    input  wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    input  wire                                  gap_enable,
    input  wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,

    // input
    input  wire                                  in_enable,
    input  wire [PARALLEL_PC*WORD_W-1:0]         in_data,
    input  wire [PARALLEL_PC*WORD_W-1:0]         kernel_data,
    input  wire [PARALLEL_PC*WORD_W-1:0]         bias_data,
    input  wire [PARALLEL_PC*WORD_W-1:0]         residual_data,
    // resi data ?äî ?ô∏Î∂?(Ïª®Ìä∏Î°§Îü¨)?óê?Ñú Î∞õÏùå : MAC ?úà?èÑ?ö∞ ÎßàÏ?Îß? ?ûÖ?†• ?Å¥?ü≠?óê ?ú†?ö®
    // MAC Í≤∞Í≥º???ùò ?†ï?†¨?? ?Ç¥Î∂? residual_data_capture FIFO Í∞? ?ã¥?ãπ

    // output
    output reg                                   out_enable,
    output reg  [WORD_W-1:0]                     out_data
);
//=======================================================================
// Local Reset Distribution
//=======================================================================
(* DONT_TOUCH = "TRUE" *) reg nrst_mac;
(* DONT_TOUCH = "TRUE" *) reg nrst_res;
(* DONT_TOUCH = "TRUE" *) reg nrst_relu;
(* DONT_TOUCH = "TRUE" *) reg nrst_pool;
(* DONT_TOUCH = "TRUE" *) reg nrst_ctrl;

always @(posedge clk or negedge nrst)
begin
    if (!nrst)
    begin
        nrst_mac  <= 1'b0;
        nrst_res  <= 1'b0;
        nrst_relu <= 1'b0;
        nrst_pool <= 1'b0;
        nrst_ctrl <= 1'b0;
    end
    else
    begin
        nrst_mac  <= 1'b1;
        nrst_res  <= 1'b1;
        nrst_relu <= 1'b1;
        nrst_pool <= 1'b1;
        nrst_ctrl <= 1'b1;
    end
end
    //=======================================================================
    // data
    //=======================================================================
    wire [PARALLEL_PC*WORD_W-1:0] mac_out;
    wire [PARALLEL_PC*WORD_W-1:0] ReLU_out;
    wire [PARALLEL_PC*WORD_W-1:0] residual_out;
    wire [WORD_W-1:0]             pooling_out;
    wire [PARALLEL_PC*WORD_W-1:0] residual_skip;      // MAC Í≤∞Í≥º?? ?†ï?†¨?êú residual (packed)
    wire                          residual_overflow;  // ?îîÎ≤ÑÍ∑∏?ö© (FIFO ?ÑòÏπ?, sticky)


    //=======================================================================
    // valid
    //=======================================================================
    // Î™®Îìà -> ?îîÏΩîÎçî (lane Î≥?)
    wire [PARALLEL_PC-1:0] valid_out_mac;
    wire [PARALLEL_PC-1:0] valid_out_relu;
    wire [PARALLEL_PC-1:0] valid_out_residual;
    wire                   valid_out_pooling;

    // ?îîÏΩîÎçî -> Î™®Îìà
    wire mac_valid_in;
    wire relu_valid_in;
    wire residual_valid_in;
    wire pooling_valid_in;
    wire chain_valid_out;

    //=======================================================================
    // config ?†àÏß??ä§?Ñ∞
    //=======================================================================
    reg mac_enable_reg;
    reg relu_enable_reg;
    reg residual_enable_reg;
    reg pooling_enable_reg;
    reg gap_enable_reg;
    
    always @(posedge clk or negedge nrst_ctrl)
    begin
        if (!nrst_ctrl)
        begin
            mac_enable_reg          <= 1'b0;
            relu_enable_reg         <= 1'b0;
            residual_enable_reg     <= 1'b0;
            pooling_enable_reg      <= 1'b0;
            gap_enable_reg          <= 1'b0;            
            out_data                <= {WORD_W{1'b0}};
            out_enable              <= 1'b0;
        end
        else
        begin
            mac_enable_reg      <= mac_enable;
            relu_enable_reg     <= relu_enable;
            residual_enable_reg <= residual_enable;
            pooling_enable_reg  <= pooling_enable;
            gap_enable_reg      <= gap_enable;
            out_data            <= pooling_out;
            out_enable          <= chain_valid_out;           
        end
    end

    //=======================================================================
    // valid Ï≤¥Ïù∏ ?îîÏΩîÎçî
    //=======================================================================
    // Í∫ºÏßÑ Î∏îÎ°ù?ùò valid Î•? 1?Å¥?ü≠ Ïß??ó∞?ïò?äî ?†àÏß??ä§?Ñ∞Í∞? dcd ?ïà?óê ?ûà?ñ¥ clk / reset ?ó∞Í≤?
    conv_valid_dcd uut_valid_dcd
    (
        .clk                (clk),
        .nrst               (nrst_ctrl),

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
    // residual ?†ï?†¨ FIFO
    //   push : MAC ?úà?èÑ?ö∞ ÎßàÏ?Îß? ?ûÖ?†• ?Å¥?ü≠?ùò residual_data
    //   pop  : MAC valid_out ?Å¥?ü≠ -> Í∞ôÏ? ?Å¥?ü≠?óê residual ?ùò data_skip ?úºÎ°? ?Ç¨?ö©
    //   reset ?? MAC Í≥? Í∞ôÏ? ???ù¥Î∞? (rst_reg_all ?óê?Ñú 1?ã®) ?ù¥?ùº ?úà?èÑ?ö∞ Ïπ¥Ïö¥?Ñ∞Í∞? MAC Í≥? Í∞ôÏù¥ ?ãú?ûë
    //=======================================================================
    residual_data_capture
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
        .nrst               (nrst_res),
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
    // lane: MAC -> residual -> ReLU
    //=======================================================================
    genvar i;
    generate
    for (i = 0; i < PARALLEL_PC; i = i + 1)
    begin : g_lane

        mac_packed
        #(
            .WORD_W   (WORD_W),
            .ACC_W    (WORD_W*2+1),
            .ITER_CNT (BITWIDTH_MAC_ITERATION)
        )
        uut_mac
        (
            .clk       (clk),
            .rst_n     (nrst_mac),
            .enable    (mac_enable_reg),
            .valid_in  (mac_valid_in),
            .iter      (mac_iteration),
            .fmap_in   (in_data[i*WORD_W +: WORD_W]),
            .weight_in (kernel_data[i*WORD_W +: WORD_W]),
            .bias_in   (bias_data[i*WORD_W +: WORD_W]),
            .valid_out (valid_out_mac[i]),
            .data_out  (mac_out[i*WORD_W +: WORD_W])
        );



        residual_packed
        #(
            .WORD_W (WORD_W)
        )
        uut_residual
        (
            .clk       (clk),
            .rst_n     (nrst_res),
            .enable    (residual_enable_reg),
            .valid_in  (residual_valid_in),
            .data_in   (mac_out[i*WORD_W +: WORD_W]),
            .data_skip (residual_skip[i*WORD_W +: WORD_W]),
            .valid_out (valid_out_residual[i]),
            .data_out  (residual_out[i*WORD_W +: WORD_W])
        );

        ReLU_packed
        #(
            .WORD_W (WORD_W)
        )
        uut_ReLU
        (
            .clk       (clk),
            .rst_n     (nrst_relu),
            .enable    (relu_enable_reg),
            .valid_in  (relu_valid_in),
            .data_in   (residual_out[i*WORD_W +: WORD_W]),
            .valid_out (valid_out_relu[i]),
            .data_out  (ReLU_out[i*WORD_W +: WORD_W])
        );
    end
    endgenerate

    //=======================================================================
    // pooling (lane 0)
    //=======================================================================
    pooling_packed
    #(
        .WORD_W       (WORD_W),
        .ACC_W        (WORD_W*2+1),
        .MAX_ITER_CNT (BITWIDTH_POOLING_ITERATION),
        .AVG_ITER_CNT (BITWIDTH_GAP_ITERATION)
    )
    uut_pooling
    (
        .clk        (clk),
        .rst_n      (nrst_pool),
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