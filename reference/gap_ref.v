`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/16 18:50:24
// Design Name: AI Accelerator Core
// Module Name: gap_ref
// Project Name: AI Accelerator
// Target Devices: Zed Board
// Tool Versions: Vivado 2022.2
// Description: 
// Dependencies: saturate_ref.v
// Revision:
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////

module gap_ref #(
    parameter integer WORD_W    = 16,
    parameter integer ACC_W     = WORD_W*2+1,
    parameter integer ITER_CNT  = 5,
    parameter integer GAP_ROUND = 0
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     enable,
    input  wire                     valid_in,
    input  wire [ITER_CNT-1:0]      iter,
    input  wire signed [WORD_W-1:0] data_in,

    output reg                      valid_out,
    output reg  signed [WORD_W-1:0] data_out
);

    localparam integer SHIFT_W = (ITER_CNT > 1) ? $clog2(ITER_CNT) : 1;

    function automatic [SHIFT_W-1:0] pow(input [ITER_CNT-1:0] value);
        integer i;
        begin
            pow = {SHIFT_W{1'b0}};
            for (i = 0; i < ITER_CNT; i = i + 1)
                if (value[i]) pow = i;
        end
    endfunction

    //=======================================================================
    // window counter (size latched on the first input)
    //=======================================================================
    reg  [ITER_CNT-1:0] count;
    reg  [ITER_CNT-1:0] last_reg;
    reg  [SHIFT_W-1:0]  shift_reg;

    wire take     = enable && valid_in;
    wire is_first = (count == {ITER_CNT{1'b0}});
    wire is_last  = is_first ? (iter <= 1) : (count == last_reg);

    //=======================================================================
    // sum
    //=======================================================================
    reg  signed [ACC_W-1:0] accumulator;
    wire signed [ACC_W-1:0] extended_in = data_in;
    wire signed [ACC_W-1:0] total       = is_first ? extended_in : accumulator + extended_in;

    wire [SHIFT_W-1:0]      shift_now = pow(iter);
    wire signed [ACC_W-1:0] half_now  = (GAP_ROUND == 0 || shift_now == 0) ? {ACC_W{1'b0}}
                                      : ({{(ACC_W-1){1'b0}}, 1'b1} <<< (shift_now - 1'b1));
    wire signed [ACC_W-1:0] half_m1_now = (half_now == 0) ? {ACC_W{1'b0}} : half_now - 1'b1;
    reg  signed [ACC_W-1:0] half_reg;
    reg  signed [ACC_W-1:0] half_m1_reg;

    reg                     pending_enable;
    reg  signed [ACC_W-1:0] pending_sum;
    reg         [SHIFT_W-1:0] pending_shift;
    reg  signed [ACC_W-1:0] pending_rnd;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            count          <= {ITER_CNT{1'b0}};
            last_reg       <= {ITER_CNT{1'b0}};
            shift_reg      <= {SHIFT_W{1'b0}};
            half_reg       <= {ACC_W{1'b0}};
            half_m1_reg    <= {ACC_W{1'b0}};
            accumulator    <= {ACC_W{1'b0}};
            pending_enable <= 1'b0;
            pending_sum    <= {ACC_W{1'b0}};
            pending_shift  <= {SHIFT_W{1'b0}};
            pending_rnd    <= {ACC_W{1'b0}};
        end else begin
            pending_enable <= take && is_last;

            if (take) begin
                if (is_first) begin
                    last_reg  <= iter - 1'b1;
                    shift_reg <= shift_now;
                    half_reg    <= half_now;
                    half_m1_reg <= half_m1_now;
                end

                if (is_last) begin
                    count         <= {ITER_CNT{1'b0}};
                    pending_sum   <= total;
                    pending_shift <= is_first ? {SHIFT_W{1'b0}} : shift_reg;
                    pending_rnd   <= is_first      ? {ACC_W{1'b0}} :
                                     (total < 0)   ? half_m1_reg   : half_reg;
                end else begin
                    count       <= count + 1'b1;
                    accumulator <= total;
                end
            end else if (valid_in) begin
                // input while disabled (another mode) : drop an unfinished window
                count <= {ITER_CNT{1'b0}};
            end
        end
    end

    wire signed [ACC_W:0] sum_ext  = {pending_sum[ACC_W-1], pending_sum};
    wire signed [ACC_W:0] rnd_ext  = {1'b0, pending_rnd};
    wire signed [ACC_W:0] shifted  = (sum_ext + rnd_ext) >>> pending_shift;
    wire signed [WORD_W-1:0] average;

    saturate_ref #(
        .IN_W     (ACC_W + 1),
        .OUT_W    (WORD_W)
    ) u_saturate (
        .data_in  (shifted),
        .data_out (average)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_out <= 1'b0;
            data_out  <= {WORD_W{1'b0}};
        end else begin
            valid_out <= pending_enable;
            if (pending_enable) data_out <= average;   // result first
            else if (!enable)   data_out <= data_in;   // bypass
        end
    end
endmodule