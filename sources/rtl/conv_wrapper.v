`timescale 1ns / 1ps
//==============================================================================
// conv_top_wrapper.v  -  test / timing-sim wrapper for conv_top
//------------------------------------------------------------------------------
//  * ?è¨?ä∏?äî conv_top Í≥? ?èô?ùº -> TB ?óê?Ñú Î™®Îìà ?ù¥Î¶ÑÎßå Î∞îÍøî?Ñú ?Ç¨?ö©
//  * Î™®Îì† ?ûÖ?†• : IOB FF Î°? 1?ã® ?ì±Î°?  -> Î™®Îì† ?ûÖ?†• ÎπÑÌä∏Í∞? Í∞ôÏ? ?Å¥?ü≠ ?ó£Ïß??óê Ï∫°Ï≤ò?ê®
//                (?? -> ?Ç¥Î∂? Î°úÏßÅ Í≤ΩÎ°úÍ∞? ÎπÑÌä∏ÎßàÎã§ ?ã¨?ùº ?Ç¨?ù¥?Å¥?ù¥ ?ñ¥Í∏ãÎÇò?äî Î¨∏Ï†ú ?†úÍ±?)
//  * Î™®Îì† Ï∂úÎ†• : IOB FF Î°? 1?ã® ?ì±Î°?  -> clk-to-pad Ïß??ó∞?ù¥ ÎπÑÌä∏ÎßàÎã§ Í∑†Ïùº
//  * nrst     : async assert / sync deassert 2-FF ?èôÍ∏∞Ìôî
//  * Ïß??ó∞     : conv_top ??Îπ? +2 ?Å¥?ü≠ (?ûÖ?†• 1 + Ï∂úÎ†• 1)
//  * residual_data : ?ã§Î•? ?ûÖ?†•Í≥? Í∞ôÏù¥ IOB FF 1?ã® -> in_enable Í≥ºÏùò ?Å¥?ü≠ Í¥?Í≥? ?ú†Ïß?
//==============================================================================
module conv_top_wrapper
#(
    parameter integer WORD_W                     = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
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

    // output
    output wire                                  out_enable,
    output wire [WORD_W-1:0]                     out_data
);

    //=======================================================================
    // reset synchronizer (async assert, sync deassert)
    //=======================================================================
    (* ASYNC_REG = "TRUE" *) reg [1:0] nrst_sync;

    always @(posedge clk or negedge nrst)
    begin
        if (!nrst)
            nrst_sync <= 2'b00;
        else
            nrst_sync <= {nrst_sync[0], 1'b1};
    end
(* DONT_TOUCH = "TRUE" *) reg nrst_config;
(* DONT_TOUCH = "TRUE" *) reg nrst_mac_iter;
(* DONT_TOUCH = "TRUE" *) reg nrst_pool_iter;
(* DONT_TOUCH = "TRUE" *) reg nrst_gap_iter;

(* DONT_TOUCH = "TRUE" *) reg nrst_input;
(* DONT_TOUCH = "TRUE" *) reg nrst_kernel;
(* DONT_TOUCH = "TRUE" *) reg nrst_bias;
(* DONT_TOUCH = "TRUE" *) reg nrst_skip;
(* DONT_TOUCH = "TRUE" *) reg nrst_core;
(* DONT_TOUCH = "TRUE" *) reg nrst_output;

always @(posedge clk or negedge nrst)
begin
    if (!nrst)
    begin
        nrst_config    <= 1'b0;
        nrst_mac_iter  <= 1'b0;
        nrst_pool_iter <= 1'b0;
        nrst_gap_iter  <= 1'b0;

        nrst_input     <= 1'b0;
        nrst_kernel    <= 1'b0;
        nrst_bias      <= 1'b0;
        nrst_skip      <= 1'b0;
        nrst_core      <= 1'b0;
        nrst_output    <= 1'b0;
    end
    else
    begin
        nrst_config    <= nrst_sync[1];
        nrst_mac_iter  <= nrst_sync[1];
        nrst_pool_iter <= nrst_sync[1];
        nrst_gap_iter  <= nrst_sync[1];

        nrst_input     <= nrst_sync[1];
        nrst_kernel    <= nrst_sync[1];
        nrst_bias      <= nrst_sync[1];
        nrst_skip      <= nrst_sync[1];
        nrst_core      <= nrst_sync[1];
        nrst_output    <= nrst_sync[1];
    end
end
    //=======================================================================
    // input registers (IOB)
    //=======================================================================
    (* IOB = "TRUE" *) reg                                  mac_enable_q;
    (* IOB = "TRUE" *) reg [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration_q;
    (* IOB = "TRUE" *) reg                                  residual_enable_q;
    (* IOB = "TRUE" *) reg                                  relu_enable_q;
    (* IOB = "TRUE" *) reg                                  pooling_enable_q;
    (* IOB = "TRUE" *) reg [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration_q;
    (* IOB = "TRUE" *) reg                                  gap_enable_q;
    (* IOB = "TRUE" *) reg [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration_q;
    (* IOB = "TRUE" *) reg                                  in_enable_q;
    (* IOB = "TRUE" *) reg [PARALLEL_PC*WORD_W-1:0]         in_data_q;
    (* IOB = "TRUE" *) reg [PARALLEL_PC*WORD_W-1:0]         kernel_data_q;
    (* IOB = "TRUE" *) reg [PARALLEL_PC*WORD_W-1:0]         bias_data_q;
    (* IOB = "TRUE" *) reg [PARALLEL_PC*WORD_W-1:0]         residual_data_q;

// Group 1 : Configuration Reset (54 bits)
// Group 1 : Enable / Valid Reset
always @(posedge clk or negedge nrst_config)
begin
    if (!nrst_config)
    begin
        mac_enable_q      <= 1'b0;
        residual_enable_q <= 1'b0;
        relu_enable_q     <= 1'b0;
        pooling_enable_q  <= 1'b0;
        gap_enable_q      <= 1'b0;
        in_enable_q       <= 1'b0;
    end
    else
    begin
        mac_enable_q      <= mac_enable;
        residual_enable_q <= residual_enable;
        relu_enable_q     <= relu_enable;
        pooling_enable_q  <= pooling_enable;
        gap_enable_q      <= gap_enable;
        in_enable_q       <= in_enable;
    end
end

// Group 2 : MAC Iteration Reset
always @(posedge clk or negedge nrst_mac_iter)
begin
    if (!nrst_mac_iter)
        mac_iteration_q <= {BITWIDTH_MAC_ITERATION{1'b0}};
    else
        mac_iteration_q <= mac_iteration;
end

// Group 3 : Pooling Iteration Reset
always @(posedge clk or negedge nrst_pool_iter)
begin
    if (!nrst_pool_iter)
        pooling_iteration_q <= {BITWIDTH_POOLING_ITERATION{1'b0}};
    else
        pooling_iteration_q <= pooling_iteration;
end

// Group 4 : GAP Iteration Reset
always @(posedge clk or negedge nrst_gap_iter)
begin
    if (!nrst_gap_iter)
        gap_iteration_q <= {BITWIDTH_GAP_ITERATION{1'b0}};
    else
        gap_iteration_q <= gap_iteration;
end

// Group 2 : Input / Kernel Reset (32 bits)
always @(posedge clk or negedge nrst_input)
begin
    if (!nrst_input)
        in_data_q <= 0;
    else
        in_data_q <= in_data;
end

always @(posedge clk or negedge nrst_kernel)
begin
    if (!nrst_kernel)
        kernel_data_q <= 0;
    else
        kernel_data_q <= kernel_data;
end
// Group 3 : Bias Reset (16 bits)
always @(posedge clk or negedge nrst_bias)
begin
    if (!nrst_bias)
        bias_data_q <= {(PARALLEL_PC*WORD_W){1'b0}};
    else
        bias_data_q <= bias_data;
end

// Group 4 : Residual Reset (16 bits)
always @(posedge clk or negedge nrst_skip)
begin
    if (!nrst_skip)
        residual_data_q <= {(PARALLEL_PC*WORD_W){1'b0}};
    else
        residual_data_q <= residual_data;
end

    //=======================================================================
    // core
    //=======================================================================
    wire                 core_out_enable;
    wire [WORD_W-1:0]    core_out_data;

    conv_top
    #(
        .WORD_W                     (WORD_W),
        .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
        .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
        .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
        .PARALLEL_PC                (PARALLEL_PC),
        .PARALLEL_PF                (PARALLEL_PF)
    )
    u_conv_top
    (
        .clk               (clk),
        .nrst              (nrst_core),
        .mac_enable        (mac_enable_q),
        .mac_iteration     (mac_iteration_q),
        .residual_enable   (residual_enable_q),
        .relu_enable       (relu_enable_q),
        .pooling_enable    (pooling_enable_q),
        .pooling_iteration (pooling_iteration_q),
        .gap_enable        (gap_enable_q),
        .gap_iteration     (gap_iteration_q),
        .in_enable         (in_enable_q),
        .in_data           (in_data_q),
        .kernel_data       (kernel_data_q),
        .bias_data         (bias_data_q),
        .residual_data     (residual_data_q),
        .out_enable        (core_out_enable),
        .out_data          (core_out_data)
    );

    //=======================================================================
    // output registers (IOB)
    //=======================================================================
    (* IOB = "TRUE" *) reg              out_enable_q;
    (* IOB = "TRUE" *) reg [WORD_W-1:0] out_data_q;

    always @(posedge clk or negedge nrst_output)
    begin
        if (!nrst_output)
        begin
            out_enable_q <= 1'b0;
            out_data_q   <= {WORD_W{1'b0}};
        end
        else
        begin
            out_enable_q <= core_out_enable;
            out_data_q   <= core_out_data;
        end
    end

    assign out_enable = out_enable_q;
    assign out_data   = out_data_q;

endmodule