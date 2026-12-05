// 잔차 덧셈 뒤의 Q5.10 표본을 한 번 등록한다. ReLU를 꺼도 valid와 데이터는 같은 단을 지난다.
module relu #(
    parameter integer BITWIDTH = 16
)(
    input  wire                       clk,
    input  wire                       nrst,
    input  wire                       enable,
    input  wire                       in_enable,
    input  wire signed [BITWIDTH-1:0] in_data,
    output reg                        out_enable,
    output reg  signed [BITWIDTH-1:0] out_data
);

    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            out_enable <= 0;
            out_data   <= 0;
        end else begin
            // 입력 공백이면 다음 단의 valid도 0이 된다. out_data는 새 표본이 올 때까지 유지한다.
            out_enable <= in_enable;
            // 최상위 비트가 1이면 음수다. ReLU를 켰을 때만 이를 0으로 바꾸고, 그 외에는 원래 비트열을 보낸다.
            if (in_enable)
                out_data <= (enable && in_data[BITWIDTH-1]) ? 0 : in_data;
        end
    end
endmodule
