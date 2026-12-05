// 부호 있는 유효 표본들에서 창마다 최댓값 한 개를 낸다. 풀링을 끄면 표본 하나가 그대로 출력 하나가 된다.
module pooling #(
    parameter integer BITWIDTH                   = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16
)(
    input  wire                                  clk,
    input  wire                                  nrst,
    input  wire                                  enable,
    input  wire [BITWIDTH_POOLING_ITERATION-1:0] iteration,
    input  wire                                  in_enable,
    input  wire signed [BITWIDTH-1:0]            in_data,
    output reg                                   out_enable,
    output reg  signed [BITWIDTH-1:0]            out_data
);

    reg  signed [BITWIDTH-1:0]                   maximum;
    reg         [BITWIDTH_POOLING_ITERATION-1:0] input_count;
    wire signed [BITWIDTH-1:0]                   next_maximum;

    // 창의 첫 표본은 이전 최댓값과 비교하지 않는다. 모두 음수인 창에서도 0이나 직전 창의 최댓값이 끼지 않는다.
    assign next_maximum = (input_count == 0 || in_data > maximum) ? in_data : maximum;

    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            out_enable  <= 0;
            out_data    <= 0;
            maximum     <= 0;
            input_count <= 0;
        end else begin
            // 기본은 출력 없음이다. 유효 입력이 없으면 현재 최댓값과 입력 수를 그대로 둔다.
            out_enable <= 0;
            if (in_enable) begin
                // 우회할 때는 창을 만들지 않는다. 유효 표본을 받은 에지에 그대로 등록하고 카운터를 비운다.
                if (!enable) begin
                    input_count <= 0;
                    out_data    <= in_data;
                    out_enable  <= 1;
                // input_count는 이번 표본 전에 받은 수다. iteration−1에서 현재 표본까지 받으면 창이 완성된다.
                end else if (input_count == iteration - 1'b1) begin
                    // 마지막 표본을 포함한 next_maximum을 내보낸다. maximum만 쓰면 마지막 값이 더 클 때 놓친다.
                    out_data    <= next_maximum;
                    out_enable  <= 1;
                    input_count <= 0;
                end else begin
                    // 마지막이 아니면 최댓값과 받은 수만 갱신하고 출력 valid는 0으로 둔다.
                    maximum     <= next_maximum;
                    input_count <= input_count + 1'b1;
                end
            end
        end
    end
endmodule
