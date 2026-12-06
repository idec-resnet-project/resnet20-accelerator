
`timescale 1ns / 1ps

module avgpool #(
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

    reg signed [ACC_W-1:0] sum;
    reg [ITER_CNT-1:0] iter_cnt;

    reg [ITER_CNT-1:0] divisor;
    reg [ITER_CNT-1:0] divisor_next;

    reg proc;
    reg done;
    reg zero_iter;

    //========================================
    // Stage 1 - Input Pipeline
    //========================================

    reg                     enable_s1;
    reg                     valid_s1;
    reg signed [WORD_W-1:0] data_s1;
    reg [ITER_CNT-1:0]      iter_s1;

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            enable_s1 <= 0;
            valid_s1  <= 0;
            data_s1   <= 0;
            iter_s1   <= 0;
        end
        else
        begin
            enable_s1 <= enable;
            valid_s1  <= valid_in;
            data_s1   <= data_in;
            iter_s1   <= iter;
        end
    end

    //========================================
    // Divisor Decode
    //========================================

    always @(*)
    begin
        case (iter_s1)
            16'd2:   divisor_next = 3'd1;
            16'd4:   divisor_next = 3'd2;
            16'd8:   divisor_next = 3'd3;
            16'd16:  divisor_next = 3'd4;
            16'd32:  divisor_next = 3'd5;
            16'd64:  divisor_next = 3'd6;
            16'd128: divisor_next = 3'd7;
            default: divisor_next = 3'd0;
        endcase
    end

    //========================================
    // Average Pooling - Down Counter
    //========================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            valid_out <= 0;
            data_out  <= 0;

            sum       <= 0;
            iter_cnt  <= 0;
            divisor   <= 0;

            proc      <= 0;
            done      <= 0;
            zero_iter <= 0;
        end
        else
        begin

            // First input
            if (enable_s1 && valid_s1 && !proc)
            begin
                sum       <= data_s1;
                iter_cnt  <= iter_s1 - 1'b1;
                divisor   <= divisor_next;

                valid_out <= 1'b0;
                proc      <= 1'b1;

                done      <= (iter_s1 == 1);
                zero_iter <= (iter_s1 == 0);
            end

            // Accumulation
            else if (proc && valid_s1 &&
                     !done && !zero_iter)
            begin
                sum      <= sum + data_s1;
                iter_cnt <= iter_cnt - 1'b1;

                done     <= (iter_cnt == 1);
            end

            // Output average
            else if (proc && done)
            begin
                data_out  <= sum >>> divisor;
                valid_out <= 1'b1;

                iter_cnt  <= 0;
                divisor   <= 0;

                proc      <= 0;
                done      <= 0;
                zero_iter <= 0;
            end

            // Clear valid
            else if (valid_out)
            begin
                valid_out <= 1'b0;
            end
        end
    end

endmodule
