
`timescale 1ns / 1ps

module maxpool #(
    parameter integer WORD_W   = 16,
    parameter integer ACC_W    = WORD_W*2+1,
    parameter integer ITER_CNT = 5
)(
    input wire                     clk,
    input wire                     rst_n,
    input wire                     enable,
    input wire                     valid_in,
    input wire [ITER_CNT-1:0]      iter,
    input wire signed [WORD_W-1:0] data_in,

    output reg                     valid_out,
    output reg signed [WORD_W-1:0] data_out
);

    //========================================
    // Registers
    //========================================

    reg [ITER_CNT-1:0] iter_cnt;
    reg signed [WORD_W-1:0] max;

    reg proc;
    reg done;
    reg zero_iter;

    //========================================
    // Max Pooling
    //========================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            valid_out <= 0;
            data_out  <= 0;

            iter_cnt  <= 0;
            max       <= 0;

            proc      <= 0;
            done      <= 0;
            zero_iter <= 0;
        end
        else
        begin

            // First input
            if (enable && valid_in && !proc)
            begin
                iter_cnt  <= iter - 1'b1;

                max       <= data_in;
                valid_out <= 1'b0;
                proc      <= 1'b1;

                done      <= (iter == 1);
                zero_iter <= (iter == 0);
            end

            // Accumulate maximum
            else if (proc && valid_in &&
                     !done && !zero_iter)
            begin
                iter_cnt <= iter_cnt - 1'b1;

                max <= (max < data_in)
                     ? data_in : max;

                done <= (iter_cnt == 1);
            end

            // Output result
            else if (proc && done)
            begin
                data_out  <= max;
                valid_out <= 1'b1;

                iter_cnt  <= 0;
                proc      <= 0;
                done      <= 0;
                zero_iter <= 0;
            end

            // Clear output
            else if (valid_out)
            begin
                valid_out <= 0;
                data_out  <= 0;
            end
        end
    end

endmodule
