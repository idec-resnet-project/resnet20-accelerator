// Same-clock, valid-only stream. Configuration stays stable until drained.
// 유효 표본의 합을 윈도우 길이로 나눠 반올림한 평균을 출력한다.
module general_average_pooling #(
    parameter integer BITWIDTH = 16,
    parameter integer BITWIDTH_GAP_ITERATION = 16
)(
    input wire clk,
    input wire nrst,
    input wire enable,
    input wire [BITWIDTH_GAP_ITERATION-1:0] iteration,
    input wire in_enable,
    input wire signed [BITWIDTH-1:0] in_data,
    output reg out_enable,
    output reg signed [BITWIDTH-1:0] out_data
);

    localparam integer I = BITWIDTH_GAP_ITERATION;
    localparam integer W = BITWIDTH + I;
    reg signed [W-1:0] accumulator;
    reg [I-1:0] position;
    // 위치는 1부터 세며, 마지막 표본을 포함한 total을 넘기고 다음 윈도우의 누산값을 비운다.
    wire last = !enable || position == iteration;
    wire signed [W-1:0] sample_ext = in_data;
    wire signed [W-1:0] total = accumulator + sample_ext;

    // Position is one-based so the window boundary needs only a comparison.
    always @(posedge clk) begin
        if (!nrst) begin
            accumulator <= 0;
            position <= 1;
        end else if (in_enable) begin
            accumulator <= last ? 0 : total;
            position <= last ? 1 : position + 1'b1;
        end
    end

    reg signed [W-1:0] window_sum;
    reg [W-1:0] magnitude, numerator;
    reg [I-1:0] sum_den, mag_den, num_den;
    reg mag_negative, num_negative;
    // 우회할 때도 같은 나눗셈 경로를 쓰되 표본 하나를 분자로, 1을 분모로 보낸다.
    always @(posedge clk) begin
        window_sum <= enable ? total : sample_ext;
        sum_den <= enable ? iteration : 1;
        magnitude <= window_sum[W-1] ? -window_sum : window_sum;
        mag_negative <= window_sum[W-1];
        mag_den <= sum_den;
        // 합의 절댓값에 분모의 절반(내림)을 더해 정수 나눗셈만으로 반올림한다.
        numerator <= magnitude + (mag_den >> 1);
        num_den <= mag_den;
        num_negative <= mag_negative;
    end

    // Even rounded means stay within the input rails, so BITWIDTH trials suffice.
    wire [I-1:0] rem_stage [0:BITWIDTH-1], den_stage [0:BITWIDTH-1];
    wire [BITWIDTH-1:0] bits_stage [0:BITWIDTH];
    wire neg_stage [0:BITWIDTH];
    assign rem_stage[0] = numerator[W-1:BITWIDTH];
    assign bits_stage[0] = numerator[BITWIDTH-1:0];
    assign den_stage[0] = num_den;
    assign neg_stage[0] = num_negative;
    genvar b;
    // 각 단에서 나머지에 다음 비트를 붙인다. 분모를 뺄 수 있으면 몫에 1을 넣고 뺀 나머지를 넘긴다.
    generate for (b=0; b<BITWIDTH; b=b+1) begin : quotient_bit
        wire [I:0] shifted = {rem_stage[b], bits_stage[b][BITWIDTH-1]};
        // 0 <= shifted < 2*den, so the top difference bit is the borrow.
        wire borrow;
        if (b < BITWIDTH-1) begin : next_trial
            wire [I:0] diff = shifted - {1'b0, den_stage[b]};
            assign borrow = diff[I];
            reg [I-1:0] r, d;
            always @(posedge clk) begin
                r <= diff[I] ? shifted[I-1:0] : diff[I-1:0];
                d <= den_stage[b];
            end
            assign rem_stage[b+1] = r;
            assign den_stage[b+1] = d;
        end else begin : last_trial
            // MSB of shifted-den, without computing a discarded remainder.
            assign borrow = shifted[I] ^ (shifted[I-1:0] < den_stage[b]);
        end
        reg [BITWIDTH-1:0] q;
        reg negative;
        always @(posedge clk) begin
            q <= (bits_stage[b] << 1) | {{(BITWIDTH-1){1'b0}}, !borrow};
            negative <= neg_stage[b];
        end
        assign bits_stage[b+1] = q;
        assign neg_stage[b+1] = negative;
    end endgenerate

    // Last sample at edge t; registered result at edge t + BITWIDTH + 3.
    // 윈도우 끝의 valid를 몫과 같은 지연으로 보내고, 출력할 때 원래 부호를 복원한다.
    reg [BITWIDTH+2:0] valid_pipe;
    always @(posedge clk) begin
        if (!nrst) begin
            valid_pipe <= 0;
            out_enable <= 0;
            out_data <= 0;
        end else begin
            valid_pipe <= {valid_pipe[BITWIDTH+1:0], in_enable && last};
            out_enable <= valid_pipe[BITWIDTH+2];
            if (valid_pipe[BITWIDTH+2])
                out_data <= neg_stage[BITWIDTH] ? -bits_stage[BITWIDTH] : bits_stage[BITWIDTH];
        end
    end
endmodule
