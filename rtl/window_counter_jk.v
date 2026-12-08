// MAC 윈도우 카운터
`timescale 1ns / 1ps
// iter는 첫 입력에서만 사용, iter=0이면 bias만 출력
// 윈도우 중 valid/enable 중단 시 초기화

module window_counter_jk #(
    parameter integer ITER_W = 16
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire              enable,
    input  wire              valid_in,
    input  wire [ITER_W-1:0] iter,

    output wire              is_first,
    output wire              is_last,
    output wire              is_zero
);

    reg [ITER_W-1:0] remaining;
    // 상태 판단과 카운터 연산 분리
    reg active;
    wire [ITER_W-1:0] load_dec, run_dec;
    // 초기 잔여 수 및 감산 계산
    decrement_prefix_jk #(.W(ITER_W)) u_load(.value(iter), .result(load_dec));
    decrement_prefix_jk #(.W(ITER_W)) u_run(.value(remaining), .result(run_dec));
    assign is_first = (!active);
    // iter=0: 입력 1개, 곱은 0
    assign is_zero = is_first && (iter == 0);
    assign is_last = is_first ? (iter <= 1) : (remaining == 1);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            remaining <= 0;
            active <= 0;
        end else begin
            // valid 또는 enable 중단 시 윈도우 초기화
            active <= enable && valid_in && !is_last;
            if (enable && valid_in) begin
                if (is_first) remaining <= load_dec;
                else remaining <= run_dec;
            end
        end
    end
endmodule
