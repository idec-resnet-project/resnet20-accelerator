// Same-clock, valid-only stream. Configuration stays stable until drained.
// 유효 입력을 한 윈도우로 묶어 부호 있는 최댓값 하나를 출력한다.
module pooling #(
    parameter integer BITWIDTH = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16
)(
    input wire clk,
    input wire nrst,
    input wire enable,
    input wire [BITWIDTH_POOLING_ITERATION-1:0] iteration,
    input wire in_enable,
    input wire signed [BITWIDTH-1:0] in_data,
    output reg out_enable,
    output reg signed [BITWIDTH-1:0] out_data
);

    reg signed [BITWIDTH-1:0] maximum;
    reg [BITWIDTH_POOLING_ITERATION-1:0] input_count;
    // 첫 표본을 비교 기준으로 삼아 윈도우 전체가 음수여도 0이 최댓값으로 남지 않는다.
    wire signed [BITWIDTH-1:0] next_maximum =
        (input_count == 0 || in_data > maximum) ? in_data : maximum;

    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            out_enable <= 0;
            out_data <= 0;
            maximum <= 0;
            input_count <= 0;
        end else begin
            out_enable <= 0;
            // 우회할 때는 유효 입력마다 출력하고, 풀링할 때는 마지막 표본까지 비교한 뒤에만 valid를 낸다.
            if (in_enable) begin
                if (!enable) begin
                    input_count <= 0;
                    out_data <= in_data;
                    out_enable <= 1;
                end else if (input_count == iteration - 1'b1) begin
                    out_data <= next_maximum;
                    out_enable <= 1;
                    input_count <= 0;
                end else begin
                    maximum <= next_maximum;
                    input_count <= input_count + 1'b1;
                end
            end
        end
    end
endmodule
