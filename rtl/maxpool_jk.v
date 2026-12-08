// 윈도우 내 signed 최댓값 계산
`timescale 1ns / 1ps

module maxpool_jk #(
    parameter integer WORD_W   = 16,
    parameter integer ACC_W    = WORD_W*2+1,
    parameter integer ITER_CNT = 5
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     enable,
    input  wire                     valid_in,
    input  wire [ITER_CNT-1:0]      iter,
    input  wire signed [WORD_W-1:0] data_in,

    output reg                      valid_out,
    output reg  signed [WORD_W-1:0] data_out
);

    // 첫 입력에서 윈도우 크기 설정

    reg [ITER_CNT-1:0] remaining;
    // active로 첫 입력 판단
    reg active;

    wire [ITER_CNT-1:0] load_dec, run_dec;
    decrement_prefix_jk #(.W(ITER_CNT)) u_load(.value(iter), .result(load_dec));
    decrement_prefix_jk #(.W(ITER_CNT)) u_run(.value(remaining), .result(run_dec));
    wire take     = enable && valid_in;
    wire is_first = (!active);
    wire is_last  = is_first ? (iter <= 1) : (remaining == 1);

    // 최댓값

    reg  signed [WORD_W-1:0] maximum;
    // 첫 입력 초기화 및 signed 비교
    wire signed [WORD_W-1:0] next_maximum = (is_first || (data_in > maximum)) ? data_in : maximum;

    reg                      pending_enable;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            remaining <= 0;
            active <= 0;
            maximum        <= {WORD_W{1'b0}};
            pending_enable <= 1'b0;

        end else begin
            // 마지막 입력 처리 후 결과 전달
            pending_enable <= take && is_last;

            if (take) begin
                maximum <= next_maximum;
                active <= !is_last;
                if (is_first) remaining <= load_dec;
                else remaining <= run_dec;
            // 비활성 시 유효 입력으로 윈도우 초기화 (valid=0은 유지)
            end else if (valid_in) begin
                // 비활성 상태의 입력은 미완성 윈도우 초기화
                active <= 0;
            end
        end
    end

    // 출력

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_out <= 1'b0;
            data_out  <= {WORD_W{1'b0}};
        end else begin
            valid_out <= pending_enable;
            if (pending_enable) data_out <= maximum; 
            else if (!enable)   data_out <= data_in;
        end
    end

endmodule
