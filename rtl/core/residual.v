// 같은 좌표의 MAC 결과와 단축 경로 값을 더해 포화한다. 첫 에지에 합을 잡고 다음 에지에 결과와 valid를 낸다.
module residual #(
    parameter integer BITWIDTH = 16
)(
    input  wire                       clk,
    input  wire                       nrst,
    input  wire                       enable,
    input  wire                       in_enable,
    input  wire signed [BITWIDTH-1:0] in_data,
    input  wire signed [BITWIDTH-1:0] skip_data,
    output reg                        out_enable,
    output reg  signed [BITWIDTH-1:0] out_data
);

    reg                     pending_enable;
    reg signed [BITWIDTH:0] sum;

    // 두 Q5.10 정수를 signed로 17비트까지 부호 확장해 더한다. 잔차를 끄면 같은 폭의 덧셈에서 0을 더하므로 지연은 같다.
    always @(posedge clk)
        sum <= $signed(in_data) + (enable ? $signed(skip_data) : $signed({BITWIDTH{1'b0}}));

    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            pending_enable <= 0;
            out_enable     <= 0;
            out_data       <= 0;
        end else begin
            // sum은 입력 공백에도 갱신된다. pending_enable로 그 합이 유효한 입력에서 왔는지 표시한다.
            pending_enable <= in_enable;
            // 직전 에지에 잡은 합과 같은 표본의 valid를 내보낸다.
            out_enable     <= pending_enable;
            if (pending_enable) begin
                // 17비트 합이 16비트에 들어가려면 상위 두 비트가 같은 부호여야 한다.
                case (sum[BITWIDTH:BITWIDTH-1])
                    // 01은 양의 초과다. 예: 0x7FFF+1은 32768이므로 0x7FFF에 고정한다.
                    2'b01:   out_data <= {1'b0, {(BITWIDTH-1){1'b1}}};
                    // 10은 음의 초과다. 예: −32768−1은 0x8000(−32768)에 고정한다.
                    2'b10:   out_data <= {1'b1, {(BITWIDTH-1){1'b0}}};
                    // 유효한 합의 상위 비트가 00 또는 11이면 부호 확장 비트만 버려도 값이 같다.
                    default: out_data <= sum[BITWIDTH-1:0];
                endcase
            end
        end
    end
endmodule
