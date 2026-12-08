// ReLU (음수는 0, 양수는 유지)
`timescale 1ns / 1ps
// WORD_W >= 2
module relu_jk #(parameter integer WORD_W = 16)(
    input wire clk, rst_n, enable, valid_in,
    input wire signed [WORD_W-1:0] data_in,
    output reg valid_out,
    output reg signed [WORD_W-1:0] data_out
);
    reg pending_valid;
    // 부호 비트를 제외한 결과 저장
    reg [WORD_W-2:0] pending_mag;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pending_valid <= 1'b0;
            // 음수 입력은 0으로 마스킹
            pending_mag <= 0;
            valid_out <= 1'b0;
            data_out <= 0;
        end else begin
            pending_valid <= enable && valid_in;
            // valid일 때만 pending_mag 사용
            pending_mag <= data_in[WORD_W-2:0] &
                           {(WORD_W-1){~data_in[WORD_W-1]}};
            // valid 전달 및 비활성 시 bypass
            valid_out <= pending_valid;
            if (pending_valid)
                data_out <= {1'b0, pending_mag};
            else if (!enable)
                data_out <= data_in;
        end
    end
endmodule
