//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 12:54:19
// Design Name:
// Module Name: maxpool
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   Max Pooling : 윈도우 입력 iter 개 중 최댓값 1개를 출력
//
//   [동작] (상태 = proc / iter_cnt)
//     1) 대기 (iter_cnt = 0) : enable && valid_in 이면 첫 입력으로 max 초기화, iter 래치, iter_cnt = 1
//     2) 수집 (proc = 1)     : valid_in 마다 max 갱신, iter_cnt + 1  (iter_cnt < iter_reg 동안)
//     3) 출력                : iter_cnt == iter_reg 가 되면 다음 클럭에 data_out = max, valid_out 1 clk 펄스
//     4) 그 다음 클럭에 valid_out / data_out 을 0 으로 내림
//   => 윈도우 마지막 입력 후 1 clk 뒤에 valid_out
//
//   [주의]
//     * iter 는 1 이상이어야 함 (iter = 0 이면 iter_cnt(1) 가 iter_reg(0) 와 같아지지 않아 proc 이 풀리지 않음)
//     * 출력 클럭에 들어온 valid_in 은 받지 않음 -> 윈도우 사이에 1 clk 이상 간격 필요
//     * 윈도우가 시작되면 enable 이 내려가도 그 윈도우는 끝까지 진행 (proc 기준)
//     * ACC_W 는 사용하지 않음 (avgpool 과 파라미터 모양을 맞추기 위함)
//
// Dependencies:
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////

`timescale 1ns / 1ps

module maxpool #(
    parameter integer WORD_W = 16,              // 데이터 비트폭
    parameter integer ACC_W = WORD_W*2+1,       // (미사용)
    parameter integer ITER_CNT = 5              // iter 포트 비트폭
)(
    input wire                      clk,
    input wire                      rst_n,      // active-low, 비동기 리셋
    input wire                      enable,     // 1 이면 새 윈도우 시작 가능
    input wire                      valid_in,   // 입력 유효
    input wire        [ITER_CNT-1:0]iter,       // 윈도우 크기 (입력 개수, 첫 입력 클럭에 래치)
    input wire signed [WORD_W-1:0]  data_in,

    output reg                      valid_out,  // 결과 유효 (1 clk 펄스)
    output reg signed [WORD_W-1:0]  data_out    // 윈도우 최댓값
    );

    reg        [ITER_CNT-1:0] iter_cnt;         // 지금까지 받은 입력 수
    reg        [ITER_CNT-1:0] iter_reg;         // 래치된 윈도우 크기
    reg signed [WORD_W-1:0]   max;              // 현재까지의 최댓값
    reg                       proc;             // 윈도우 처리 중
    always @(posedge clk or negedge rst_n)
    begin
        if(!rst_n)
        begin
            valid_out   <= 0;
            data_out    <= 0;
            iter_cnt    <= 0;
            iter_reg    <= 0;
            max         <= 0;
            proc        <= 0;
        end
        else
        begin
            // 1) 윈도우 첫 입력 : max 초기화 + iter 래치
            if(enable && valid_in && (iter_cnt == 0))
            begin
                iter_cnt    <= 1;
                iter_reg    <= iter;
                max         <= data_in;
                valid_out   <= 0;
                proc        <= 1;
            end
            // 2) 나머지 입력 : 최댓값 갱신
            else if(proc && valid_in && (iter_cnt < iter_reg))
            begin
                iter_cnt    <= iter_cnt + 1;
                max         <= (max < data_in) ? data_in : max;
            end

            // 3) 입력을 다 받음 : 결과 출력 후 대기 상태로
            else if(proc && (iter_cnt == iter_reg))
            begin
                data_out    <= max;
                valid_out   <= 1;
                iter_cnt    <= 0;
                proc        <= 0;
            end
            // 4) valid_out 펄스 내림
            else if(valid_out)
            begin
                valid_out   <= 0;
                data_out    <= 0;
            end
        end
    end
endmodule
