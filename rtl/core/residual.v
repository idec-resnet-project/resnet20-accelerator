// Same-clock, valid-only stream. Configuration stays stable until drained.
// MAC 결과에 잔차를 더하고 출력 범위를 넘으면 포화시킨다. 우회할 때도 같은 두 단을 거친다.
module residual #(parameter integer BITWIDTH = 16)(
    input wire clk,
    input wire nrst,
    input wire enable,
    input wire in_enable,
    input wire signed [BITWIDTH-1:0] in_data,
    input wire signed [BITWIDTH-1:0] skip_data,
    output reg out_enable,
    output reg signed [BITWIDTH-1:0] out_data
);

    reg pending_enable;
    reg signed [BITWIDTH:0] sum;
    // 한 비트 넓은 합을 저장한다. 우회는 잔차 대신 0을 더하므로 별도 데이터 경로가 필요 없다.
    always @(posedge clk) sum <= $signed(in_data) + (enable ? $signed(skip_data) : $signed({BITWIDTH{1'b0}}));
    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            pending_enable <= 0;
            out_enable <= 0;
            out_data <= 0;
        end else begin
            pending_enable <= in_enable;
            out_enable <= pending_enable;
            if (pending_enable) begin
                // 합의 상위 두 비트가 다르면 출력 폭을 넘은 값이므로 부호에 따라 최댓값 또는 최솟값으로 제한한다.
                case (sum[BITWIDTH:BITWIDTH-1])
                    2'b01: out_data <= {1'b0,{(BITWIDTH-1){1'b1}}};
                    2'b10: out_data <= {1'b1,{(BITWIDTH-1){1'b0}}};
                    default: out_data <= sum[BITWIDTH-1:0];
                endcase
            end
        end
    end
endmodule
