// Same-clock, valid-only stream. Configuration stays stable until drained.
// 유효 표본만 한 클럭 뒤에 내보낸다. ReLU를 켜면 음수를 0으로 바꾸고, 꺼도 지연은 같다.
module relu #(parameter integer BITWIDTH = 16)(
    input wire clk,
    input wire nrst,
    input wire enable,
    input wire in_enable,
    input wire signed [BITWIDTH-1:0] in_data,
    output reg out_enable,
    output reg signed [BITWIDTH-1:0] out_data
);

    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            out_enable <= 0;
            out_data <= 0;
        end else begin
            out_enable <= in_enable;
            if (in_enable) out_data <= (enable && in_data[BITWIDTH-1]) ? 0 : in_data;
        end
    end
endmodule
