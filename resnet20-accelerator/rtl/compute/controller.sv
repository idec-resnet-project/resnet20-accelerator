//==========================================================================================
// ResNet-20 FPGA Controller ver.8 (2026.12.09) 100MHz standard

// AXI command handling, BRAM addressing, Core input sequencing, and output transfer
//==========================================================================================

// [SECTION 1] Module parameters and ports
// BRAM_*_CAPACITY sets the address width; memory depth is 2^CAPACITY words
module controller #(
    parameter integer CONFIG_BITWIDTH            = 32,
    parameter integer CONFIG_DATA_BITWIDTH       = 6,

    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,

    parameter integer BRAM_FEATRE_CAPACITY       = 16,
    parameter integer BRAM_KERNEL_CAPACITY       = 16,
    parameter integer KERNEL_STORAGE_WORDS       = (1 << BRAM_KERNEL_CAPACITY),
    parameter integer BRAM_BIAS_CAPACITY         = 6,

    parameter integer ADDR_BITWIDTH              = 3
)(

    // Clock, reset, and configuration
    input  wire                                  clk,
    input  wire                                  nrst,
    input  wire                                  cfg_enable,
    input  wire [CONFIG_BITWIDTH-1:0]            cfg,
    output wire [3:0]                            cfg_response,

    // Core operation controls and iteration counts
    output reg                                   mac_enable,
    output wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,
    output reg                                   residual_enable,
    output reg                                   relu_enable,
    output reg                                   pooling_enable,
    output wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    output reg                                   gap_enable,
    output wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,

    // Core data valid and buffer control signals
    output reg                                   in_enable,
    input  wire                                  out_enable,
    output reg                                   output_init_flag,

    output reg                                   is_fmem0_in,
    output reg                                   is_zero,
    output wire                                  is_feature_in,
    output wire                                  is_skip_connection,

    // AXI-Stream handshakes for input and output data
    input  wire                                  dma_feature_valid,
    output wire                                  dma_feature_ready,
    input  wire                                  dma_feature_last,
    input  wire                                  dma_kernel_valid,
    output wire                                  dma_kernel_ready,
    input  wire                                  dma_kernel_last,
    input  wire                                  dma_bias_valid,
    output wire                                  dma_bias_ready,
    input  wire                                  dma_bias_last,
    output wire                                  dma_result_valid,
    input  wire                                  dma_result_ready,
    output wire                                  dma_result_last,

    // Feature ping-pong BRAM write enables and addresses
    output wire                                  fmem_wr_enable [0:1],
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_wr_addr   [0:1],
    output wire [BRAM_FEATRE_CAPACITY-1:0]       fmem_rd_addr   [0:1],

    // Kernel BRAM control
    output wire                                  kmem_wr_enable,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_rd_addr,
    output wire [BRAM_KERNEL_CAPACITY-1:0]       kmem_wr_addr,

    // Bias BRAM control
    output wire                                  bmem_wr_enable,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_rd_addr,
    output wire [BRAM_BIAS_CAPACITY-1:0]         bmem_wr_addr,

    // Residual BRAM control
    output wire                                  rmem_wr_enable,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_rd_addr,
    output wire [BRAM_FEATRE_CAPACITY-1:0]       rmem_wr_addr
);

// [SECTION 2] Command register and FSM states

// Eight FSM states with one-hot encoding
typedef enum logic [7:0] {
    IDLE       = 8'b0000_0001,
    DECODE     = 8'b0000_0010,
    IN_FEATURE = 8'b0000_0100,
    IN_KERNEL  = 8'b0000_1000,
    IN_BIAS    = 8'b0001_0000,
    RUN        = 8'b0010_0000,
    OUTPUT     = 8'b0100_0000,
    ERROR      = 8'b1000_0000
} state_t;

state_t cstate;
reg seen_command, after_skip, input_command, output_command, skip_command;
reg stride_two, padding_one;
reg [CONFIG_BITWIDTH-1:0] command;

wire [CONFIG_DATA_BITWIDTH-1:0] command_size     = command[15:10];
wire [CONFIG_DATA_BITWIDTH-1:0] command_channels = command[27:22];

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        command         <= '0;
        input_command   <= 1'b0;
        output_command  <= 1'b0;
        skip_command    <= 1'b0;
        mac_enable      <= 1'b0;
        residual_enable <= 1'b0;
        relu_enable     <= 1'b0;
        pooling_enable  <= 1'b0;
        gap_enable      <= 1'b0;
    end else if (cstate == IDLE && cfg_enable) begin

        // cfg[7:0] selects Skip, MAC, Residual, ReLU, Pooling, GAP, Output, and Input
        command         <= cfg;
        input_command   <= cfg[0];
        output_command  <= cfg[1];
        gap_enable      <= cfg[2];
        pooling_enable  <= cfg[3];
        relu_enable     <= cfg[4];
        residual_enable <= cfg[5];
        mac_enable      <= cfg[6];
        skip_command    <= cfg[7];
    end
end

reg [3:0] response_code;
always @(*) begin
    case (cstate)
        IDLE:                                   response_code = seen_command ? 4'b0001 : 4'b0000;
        DECODE, IN_FEATURE, IN_KERNEL, IN_BIAS: response_code = 4'b0010;
        RUN:                                    response_code = 4'b0100;
        OUTPUT:                                 response_code = 4'b0110;
        default:                                response_code = 4'b1000;
    endcase
end
assign cfg_response = response_code;

// [SECTION 3] Feature, kernel, and output dimensions

reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_fw, ctrl_fc;
reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_kw, ctrl_kc;
reg [CONFIG_DATA_BITWIDTH-1:0] ctrl_ow, ctrl_oc;

// Size fields store value minus one, so add one to get the actual dimension
wire [6:0] feature_width  = {1'b0, ctrl_fw} + 7'd1;
wire [6:0] feature_chans  = {1'b0, ctrl_fc} + 7'd1;
wire [6:0] kernel_width   = {1'b0, ctrl_kw} + 7'd1;
wire [6:0] output_width   = {1'b0, ctrl_ow} + 7'd1;
wire [6:0] output_chans   = {1'b0, ctrl_oc} + 7'd1;
wire [6:0] kernel_chans   = {1'b0, ctrl_kc} + 7'd1;

wire [7:0] next_input_w_m1 = after_skip ? {2'b00, ctrl_fw} : {2'b00, ctrl_ow};
wire [7:0] next_output_w_m1 =
    (next_input_w_m1 + (command[9] ? 8'd2 : 8'd0) -
     {2'b00, command_size}) >> command[8];

wire [7:0] conv_width_calc =
    ({1'b0, feature_width} + (padding_one ? 8'd2 : 8'd0) -
     {1'b0, kernel_width}) >> stride_two;
wire [6:0] conv_width        = conv_width_calc[6:0];
wire [6:0] conv_output_width = conv_width + 7'd1;

// [SECTION 4] DECODE step control
localparam logic [3:0]
    DEC_DIMENSIONS = 4'd0,
    DEC_FEATURE_AREA = 4'd1,
    DEC_FEATURE_WORDS = 4'd2,
    DEC_KERNEL_AREA = 4'd3,
    DEC_TAPS = 4'd4,
    DEC_KERNEL_WORDS = 4'd5,
    DEC_OUTPUT_AREA = 4'd6,
    DEC_OUTPUT_WORDS = 4'd7,
    DEC_CONV_AREA = 4'd8;

// Update dimensions first, then calculate eight products in sequence
reg [3:0] decode_step;

// decode_save=0 loads multiplier operands; decode_save=1 stores the product
reg       decode_save;

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        decode_step <= DEC_DIMENSIONS;
        decode_save <= 1'b0;
    end else if (cstate != DECODE) begin
        decode_step <= DEC_DIMENSIONS;
        decode_save <= 1'b0;
    end else if (decode_step == DEC_DIMENSIONS) begin
        decode_step <= DEC_FEATURE_AREA;
    end else if (!decode_save) begin
        decode_save <= 1'b1;
    end else begin
        decode_save <= 1'b0;
        if (decode_step != DEC_CONV_AREA)
            decode_step <= decode_step + 1'b1;
    end
end

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        ctrl_fw <= '0; ctrl_fc <= '0;
        ctrl_kw <= '0; ctrl_kc <= '0;
        ctrl_ow <= '0; ctrl_oc <= '0;
        stride_two <= 1'b0;
        padding_one <= 1'b0;
    end else if (cstate == DECODE && decode_step == DEC_DIMENSIONS) begin
        if (input_command) begin
            ctrl_fw <= command_size;
            ctrl_fc <= command_channels;
            ctrl_ow <= command_size;
            ctrl_oc <= command_channels;
        end else begin
            if (!after_skip) begin
                ctrl_fw <= ctrl_ow;
                ctrl_fc <= ctrl_oc;
            end
            if (mac_enable) begin
                ctrl_kw <= command_size;
                ctrl_kc <= command_channels;
                ctrl_ow <= gap_enable ? '0 : CONFIG_DATA_BITWIDTH'(next_output_w_m1);
                ctrl_oc <= command_channels;
                stride_two <= command[8];
                padding_one <= command[9];
            end
        end
    end
end

// [SECTION 5] Word counts and shared multiplier

reg [12:0] feature_area, kernel_area, output_area, conv_area;
reg [18:0] feature_words, output_words, taps_per_output;
reg [24:0] kernel_words;

// next_multiply_* selects operands; multiply_* registers them before the DSP
reg [18:0] multiply_a, next_multiply_a;
reg [6:0]  multiply_b, next_multiply_b;

always @(*) begin
    next_multiply_a = 19'd0;
    next_multiply_b = 7'd0;
    case (decode_step)
        DEC_FEATURE_AREA:  begin next_multiply_a = feature_width;     next_multiply_b = feature_width;  end
        DEC_FEATURE_WORDS: begin next_multiply_a = feature_area;      next_multiply_b = feature_chans;  end
        DEC_KERNEL_AREA:   begin next_multiply_a = kernel_width;      next_multiply_b = kernel_width;   end
        DEC_TAPS:          begin next_multiply_a = kernel_area;       next_multiply_b = feature_chans;  end
        DEC_KERNEL_WORDS:  begin next_multiply_a = taps_per_output;   next_multiply_b = kernel_chans;   end
        DEC_OUTPUT_AREA:   begin next_multiply_a = output_width;      next_multiply_b = output_width;   end
        DEC_OUTPUT_WORDS:  begin next_multiply_a = output_area;       next_multiply_b = output_chans;   end
        DEC_CONV_AREA:     begin next_multiply_a = conv_output_width; next_multiply_b = conv_output_width; end
        default: ;
    endcase
end

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        multiply_a <= 0;
        multiply_b <= 0;
    end else if (cstate == DECODE &&
                 decode_step != DEC_DIMENSIONS && !decode_save) begin
        multiply_a <= next_multiply_a;
        multiply_b <= next_multiply_b;
    end
end

// This multiplier calculates transfer sizes and iteration counts, not Core MAC data
wire [25:0] multiply_result = multiply_a * multiply_b;

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        feature_area    <= 0;
        feature_words   <= 0;
        kernel_area     <= 0;
        taps_per_output <= 0;
        kernel_words    <= 0;
        output_area     <= 0;
        output_words    <= 0;
        conv_area       <= 0;
    end else if (cstate == DECODE && decode_save) begin
        case (decode_step)
            DEC_FEATURE_AREA:  feature_area    <= multiply_result[12:0];
            DEC_FEATURE_WORDS: feature_words   <= multiply_result[18:0];
            DEC_KERNEL_AREA:   kernel_area     <= multiply_result[12:0];
            DEC_TAPS:          taps_per_output <= multiply_result[18:0];
            DEC_KERNEL_WORDS:  kernel_words    <= multiply_result[24:0];
            DEC_OUTPUT_AREA:   output_area     <= multiply_result[12:0];
            DEC_OUTPUT_WORDS:  output_words    <= mac_enable ?
                                         (gap_enable ? {12'd0, output_chans} : multiply_result[18:0]) :
                                         feature_words;
            DEC_CONV_AREA:     conv_area       <= multiply_result[12:0];
            default: ;
        endcase
    end
end

assign mac_iteration      = BITWIDTH_MAC_ITERATION'(taps_per_output);
assign pooling_iteration  = BITWIDTH_POOLING_ITERATION'(1);
assign gap_iteration      = BITWIDTH_GAP_ITERATION'(conv_area);
assign is_feature_in      = input_command && (cstate == IN_FEATURE);
assign is_skip_connection = residual_enable;

// [SECTION 6] DMA handshakes and transfer counters

// Assert READY only in the matching input state; count accepted transfers only
assign dma_feature_ready = (cstate == IN_FEATURE);
assign dma_kernel_ready  = (cstate == IN_KERNEL);
assign dma_bias_ready    = (cstate == IN_BIAS);

wire take_feature = dma_feature_valid && dma_feature_ready;
wire take_kernel  = dma_kernel_valid  && dma_kernel_ready;
wire take_bias    = dma_bias_valid    && dma_bias_ready;

// The output counter advances only after a valid and ready transfer
wire take_result  = dma_result_valid  && dma_result_ready;

reg [18:0] cnt_feature, cnt_output, cnt_dma_output;
reg [24:0] cnt_kernel;
reg [6:0]  cnt_bias;
reg issue_done;
wire issue_core = (cstate == RUN) && !issue_done;

// Wait two clocks after entering OUTPUT before asserting VALID for BRAM read latency
assign dma_result_valid = (cstate == OUTPUT) &&
                          (cnt_dma_output >= 19'd2) &&
                          (cnt_dma_output < output_words + 19'd2);
assign dma_result_last  = dma_result_valid &&
                          (cnt_dma_output == output_words + 19'd1);

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        cnt_feature    <= 0;
        cnt_kernel     <= 0;
        cnt_bias       <= 0;
        cnt_output     <= 0;
        cnt_dma_output <= 0;
    end else begin
        if (cstate != IN_FEATURE) cnt_feature <= 0;
        else if (take_feature)    cnt_feature <= cnt_feature + 1'b1;

        if (cstate != IN_KERNEL)  cnt_kernel <= 0;
        else if (take_kernel)     cnt_kernel <= cnt_kernel + 1'b1;

        if (cstate != IN_BIAS)    cnt_bias <= 0;
        else if (take_bias)       cnt_bias <= cnt_bias + 1'b1;

        if (cstate != RUN)        cnt_output <= 0;
        else if (out_enable)      cnt_output <= cnt_output + 1'b1;

        if (cstate != OUTPUT)     cnt_dma_output <= 0;
        else if (cnt_dma_output < 2 || take_result)
                                   cnt_dma_output <= cnt_dma_output + 1'b1;
    end
end

// [SECTION 7] Feature and kernel traversal in RUN

// MAC loop order: tap_x -> tap_y -> in_ch -> out_x -> out_y -> out_ch
reg [CONFIG_DATA_BITWIDTH-1:0] out_x, out_y, in_ch;
reg [CONFIG_DATA_BITWIDTH-1:0] tap_x, tap_y, out_ch;

// Advance the next loop counter when the current counter reaches its last value
wire end_tap_x = (tap_x == ctrl_kw);
wire end_tap_y = (tap_y == ctrl_kw);
wire end_in_ch = (in_ch == ctrl_fc);
wire end_out_x = ({1'b0, out_x} == conv_width);
wire end_out_y = ({1'b0, out_y} == conv_width);

wire step_tap_y  = end_tap_x;
wire step_in_ch  = step_tap_y && end_tap_y;
wire step_out_x  = step_in_ch && end_in_ch;
wire step_out_y  = step_out_x && end_out_x;
wire step_out_ch = step_out_y && end_out_y;

// The last Core input and last Core output occur on different cycles
wire last_mac_input  = step_out_ch && (out_ch == ctrl_oc);
wire last_skip_input = (out_x == ctrl_fw) &&
                       (out_y == ctrl_fw) && (in_ch == ctrl_fc);

always @(posedge clk or negedge nrst) begin
    if (!nrst) issue_done <= 1'b0;
    else if (cstate != RUN) issue_done <= 1'b0;
    else if (issue_core && (mac_enable ? last_mac_input : last_skip_input))
        issue_done <= 1'b1;
end

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        out_x <= 0; out_y <= 0; in_ch <= 0;
        tap_x <= 0; tap_y <= 0; out_ch <= 0;
    end else if (cstate != RUN) begin
        out_x <= 0; out_y <= 0; in_ch <= 0;
        tap_x <= 0; tap_y <= 0; out_ch <= 0;
    end else if (issue_core) begin
        if (mac_enable) begin
            if (end_tap_x) tap_x <= 0;
            else           tap_x <= tap_x + 1'b1;

            if (step_tap_y) begin
                if (end_tap_y) tap_y <= 0;
                else           tap_y <= tap_y + 1'b1;
            end
            if (step_in_ch) begin
                if (end_in_ch) in_ch <= 0;
                else           in_ch <= in_ch + 1'b1;
            end
            if (step_out_x) begin
                if (end_out_x) out_x <= 0;
                else           out_x <= out_x + 1'b1;
            end
            if (step_out_y) begin
                if (end_out_y) out_y <= 0;
                else           out_y <= out_y + 1'b1;
            end
            if (step_out_ch) begin
                if (out_ch == ctrl_oc) out_ch <= 0;
                else                    out_ch <= out_ch + 1'b1;
            end
        end else begin
            if (out_x == ctrl_fw) begin
                out_x <= 0;
                if (out_y == ctrl_fw) begin
                    out_y <= 0;
                    if (in_ch == ctrl_fc) in_ch <= 0;
                    else                   in_ch <= in_ch + 1'b1;
                end else out_y <= out_y + 1'b1;
            end else out_x <= out_x + 1'b1;
        end
    end
end

// [SECTION 8] Linear BRAM address counters

// Track channel base and linear addresses to avoid per-cycle address multiplication
reg [BRAM_FEATRE_CAPACITY-1:0] feature_channel_base;
reg [BRAM_KERNEL_CAPACITY-1:0] kernel_channel_base, kernel_linear_addr;
reg [BRAM_FEATRE_CAPACITY-1:0] residual_linear_addr;

wire end_skip_channel = (out_x == ctrl_fw) && (out_y == ctrl_fw);

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        feature_channel_base <= 0;
        kernel_channel_base  <= 0;
        kernel_linear_addr   <= 0;
        residual_linear_addr <= 0;
    end else if (cstate != RUN) begin
        feature_channel_base <= 0;
        kernel_channel_base  <= 0;
        kernel_linear_addr   <= 0;
        residual_linear_addr <= 0;
    end else if (issue_core) begin
        if (mac_enable) begin
            if (step_in_ch) begin
                if (end_in_ch) feature_channel_base <= 0;
                else feature_channel_base <= feature_channel_base + {6'd0, feature_area};
            end
            if (step_out_ch) begin
                kernel_channel_base <= kernel_channel_base + {6'd0, taps_per_output};
                kernel_linear_addr  <= kernel_channel_base + {6'd0, taps_per_output};
            end else if (step_out_x) begin
                kernel_linear_addr <= kernel_channel_base;
            end else begin
                kernel_linear_addr <= kernel_linear_addr + 1'b1;
            end
            if (step_out_x)
                residual_linear_addr <= residual_linear_addr + 1'b1;
        end else if (end_skip_channel) begin
            if (end_in_ch) feature_channel_base <= 0;
            else feature_channel_base <= feature_channel_base + {6'd0, feature_area};
        end
    end
end

// v6 uses a single sequential output write address instead of separate x/y/channel counters
reg [BRAM_FEATRE_CAPACITY-1:0] write_linear_addr;

// Finish RUN only after issuing the last input and receiving all expected outputs
wire run_complete = (cstate == RUN) && issue_done &&
                    (cnt_output >= output_words);
wire advance_write = (cstate == RUN && out_enable) ||
                     (cstate == OUTPUT && (cnt_dma_output == 0 || take_result));

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        write_linear_addr <= 0;
    end else if (cstate != RUN && cstate != OUTPUT) begin
        write_linear_addr <= 0;
    end else if (run_complete) begin
        write_linear_addr <= 0;
    end else if (advance_write) begin
        if (cstate == OUTPUT &&
            (output_words == 19'd1 || cnt_dma_output == output_words))
            write_linear_addr <= 0;
        else
            write_linear_addr <= write_linear_addr + 1'b1;
    end
end

// [SECTION 9] Feature read address using row offsets

// Keep row offsets in registers instead of multiplying read_y by feature_width
reg signed [15:0] output_row_offset;
reg signed [15:0] read_row_offset;

wire signed [15:0] row_size = $signed({9'd0, feature_width});
wire signed [15:0] row_step = stride_two ? (row_size <<< 1) : row_size;
wire signed [15:0] first_row_offset =
    (mac_enable && padding_one) ? -row_size : 16'sd0;

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        output_row_offset <= 0;
        read_row_offset   <= 0;
    end else if (cstate != RUN) begin
        output_row_offset <= first_row_offset;
        read_row_offset   <= first_row_offset;
    end else if (issue_core) begin
        if (mac_enable) begin
            if (step_in_ch) begin

                if (step_out_y) begin
                    if (end_out_y) begin
                        output_row_offset <= first_row_offset;
                        read_row_offset   <= first_row_offset;
                    end else begin
                        output_row_offset <= output_row_offset + row_step;
                        read_row_offset   <= output_row_offset + row_step;
                    end
                end else begin
                    read_row_offset <= output_row_offset;
                end
            end else if (step_tap_y) begin
                read_row_offset <= read_row_offset + row_size;
            end
        end else if (out_x == ctrl_fw) begin

            if (out_y == ctrl_fw)
                read_row_offset <= 0;
            else
                read_row_offset <= read_row_offset + row_size;
        end
    end
end

// [SECTION 10] Stride, padding, and Core input valid
// Compute input coordinates from output position, stride, kernel tap, and padding
wire signed [8:0] source_x =
    ($signed({3'b000, out_x}) <<< stride_two) +
     $signed({3'b000, tap_x}) - $signed({8'b0, padding_one});
wire signed [8:0] source_y =
    ($signed({3'b000, out_y}) <<< stride_two) +
     $signed({3'b000, tap_y}) - $signed({8'b0, padding_one});

// Use is_zero for out-of-range input positions to supply zero padding
wire padded_input = (source_x < 0) || (source_y < 0) ||
                    (source_x >= $signed({2'b00, feature_width})) ||
                    (source_y >= $signed({2'b00, feature_width}));

wire [6:0] read_x = mac_enable ? source_x[6:0] : {1'b0, out_x};

// Feature address = channel base + row offset + x coordinate
wire [18:0] input_address = (mac_enable && padded_input) ? 19'd0 :
    feature_channel_base + {{3{read_row_offset[15]}}, read_row_offset} +
    {12'd0, read_x};

// On an OUTPUT handshake, present the next BRAM read address
wire [18:0] output_read_address = write_linear_addr +
    ((cstate == OUTPUT && take_result) ? 19'd1 : 19'd0);

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        in_enable <= 1'b0;
        is_zero   <= 1'b0;
    end else begin
        in_enable <= issue_core;
        is_zero   <= issue_core && mac_enable && padded_input;
    end
end

always @(*) begin
    output_init_flag = (cstate == OUTPUT) && (cnt_dma_output < 2);
end

// [SECTION 11] FSM state transitions
always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        cstate       <= IDLE;
        seen_command <= 1'b0;
        after_skip   <= 1'b0;
        is_fmem0_in  <= 1'b1;
    end else begin
        case (cstate)
            IDLE: if (cfg_enable) begin
                seen_command <= 1'b1;
                if (cfg[0]) after_skip <= 1'b0;
                cstate <= DECODE;
            end

            DECODE: if (decode_step == DEC_CONV_AREA && decode_save) begin
                // Reject commands that exceed the physical Kernel Buffer capacity
                if (mac_enable && kernel_words > KERNEL_STORAGE_WORDS) begin
                    cstate <= ERROR;
                end else begin
                    if (!after_skip) is_fmem0_in <= ~is_fmem0_in;
                    if (input_command) cstate <= IN_FEATURE;
                    else if (mac_enable) cstate <= IN_KERNEL;
                    else cstate <= RUN;
                end
            end

            // Enter ERROR if TLAST does not match the expected transfer length
            IN_FEATURE: if (take_feature) begin
                if (dma_feature_last != (cnt_feature == feature_words - 1'b1))
                    cstate <= ERROR;
                else if (dma_feature_last) cstate <= IDLE;
            end

            IN_KERNEL: if (take_kernel) begin
                if (dma_kernel_last != (cnt_kernel == kernel_words - 1'b1))
                    cstate <= ERROR;
                else if (dma_kernel_last) cstate <= IN_BIAS;
            end

            IN_BIAS: if (take_bias) begin
                if (dma_bias_last != (cnt_bias == kernel_chans - 1'b1))
                    cstate <= ERROR;
                else if (dma_bias_last) cstate <= RUN;
            end

            RUN: if (run_complete) begin
                after_skip <= skip_command;
                cstate <= output_command ? OUTPUT : IDLE;
            end

            OUTPUT: if (take_result && cnt_dma_output == output_words + 19'd1)
                cstate <= IDLE;

            ERROR: cstate <= ERROR;
            default: cstate <= ERROR;
        endcase
    end
end

// [SECTION 12] BRAM enables and address connections
// Select the feature bank used for loading or storing Core results
wire loading_feature = (cstate == IN_FEATURE) && take_feature;
wire saving_feature  = (cstate == RUN) && !input_command && out_enable;

assign fmem_wr_enable[0] = (!is_fmem0_in) && (loading_feature || saving_feature);
assign fmem_wr_enable[1] = ( is_fmem0_in) && (loading_feature || saving_feature);

// Both feature banks share an address; write enable selects the target bank
wire [BRAM_FEATRE_CAPACITY-1:0] feature_write_address =
    BRAM_FEATRE_CAPACITY'(cstate == IN_FEATURE ? cnt_feature : write_linear_addr);

// Use the output read address in OUTPUT and the Core input address in RUN
wire [BRAM_FEATRE_CAPACITY-1:0] feature_read_address =
    BRAM_FEATRE_CAPACITY'(cstate == OUTPUT ? output_read_address : input_address);

assign fmem_wr_addr[0] = feature_write_address;
assign fmem_wr_addr[1] = feature_write_address;
assign fmem_rd_addr[0] = feature_read_address;
assign fmem_rd_addr[1] = feature_read_address;

assign kmem_wr_enable = take_kernel;
assign kmem_wr_addr   = BRAM_KERNEL_CAPACITY'(cnt_kernel);
assign kmem_rd_addr   = BRAM_KERNEL_CAPACITY'(kernel_linear_addr);

assign bmem_wr_enable = take_bias;
assign bmem_wr_addr   = BRAM_BIAS_CAPACITY'(cnt_bias);
assign bmem_rd_addr   = BRAM_BIAS_CAPACITY'(out_ch);

assign rmem_wr_enable = (cstate == RUN) && skip_command && out_enable;
assign rmem_wr_addr   = BRAM_FEATRE_CAPACITY'(write_linear_addr);
assign rmem_rd_addr   = BRAM_FEATRE_CAPACITY'(residual_linear_addr);
endmodule


