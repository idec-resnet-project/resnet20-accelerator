//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 12:54:19
// Design Name:
// Module Name: avgpool
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   Average Pooling / GAP(Global Average Pooling) : 윈도우 입력 iter 개의 평균 1개를 출력
//   나눗셈기 없이 산술 시프트로 평균을 구함 -> iter 가 2 의 거듭제곱일 때만 정확한 평균
//
//   [동작] (상태 = proc / iter_cnt)
//     1) 대기 (iter_cnt = 0) : enable && valid_in 이면 sum = 첫 입력, iter 래치, iter_cnt = 1
//     2) 수집 (proc = 1)     : valid_in 마다 sum += data_in, iter_cnt + 1  (iter_cnt < iter_reg 동안)
//     3) 출력                : iter_cnt == iter_reg 가 되면 다음 클럭에 data_out = sum >>> divisor,
//                              valid_out 1 clk 펄스
//     4) 그 다음 클럭에 valid_out 을 0 으로 내림 (data_out 값은 유지)
//   => 윈도우 마지막 입력 후 1 clk 뒤에 valid_out
//
//   [divisor = log2(iter)]
//     iter = 2, 4, 8, ..., 128 -> divisor = 1 .. 7  (평균 = sum / iter, 소수점 아래 버림(-∞ 방향))
//     그 외 (1, 2 의 거듭제곱이 아닌 수, 256 이상) -> divisor = 0  (나누지 않고 sum 을 그대로 출력)
//     출력은 (sum >>> divisor) 의 하위 WORD_W 비트 (포화 처리 없음)
//
//   [주의]
//     * iter 는 1 이상이어야 함 (iter = 0 이면 iter_cnt(1) 가 iter_reg(0) 와 같아지지 않아 proc 이 풀리지 않음)
//     * 출력 클럭에 들어온 valid_in 은 받지 않음 -> 윈도우 사이에 1 clk 이상 간격 필요
//     * 윈도우가 시작되면 enable 이 내려가도 그 윈도우는 끝까지 진행 (proc 기준)
//
// Dependencies:
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////

`timescale 1ns / 1ps

module avgpool #(
    parameter integer WORD_W = 16,              // 데이터 비트폭
    parameter integer ACC_W = WORD_W*2+1,       // 합계(sum) 비트폭
    parameter integer ITER_CNT = 5              // iter 포트 비트폭
)(
    input wire clk,
    input wire rst_n,                           // active-low, 비동기 리셋
    input wire enable,                          // 1 이면 새 윈도우 시작 가능
    input wire valid_in,                        // 입력 유효
    input wire [ITER_CNT-1:0] iter,             // 윈도우 크기 (입력 개수, 첫 입력 클럭에 래치)


    input wire signed [WORD_W-1:0] data_in,


    output reg                     valid_out,   // 결과 유효 (1 clk 펄스)
    output reg signed [WORD_W-1:0] data_out     // 윈도우 평균
    );

    reg signed  [ACC_W-1:0] sum;                // 누적 합
    reg         [ITER_CNT-1:0] iter_cnt;        // 지금까지 받은 입력 수
    reg         [ITER_CNT-1:0] iter_reg;        // 래치된 윈도우 크기
    //reg signed  [WORD_W-1:0] avg_result;
    reg         [ITER_CNT-1:0] divisor;         // 오른쪽 시프트 양 = log2(iter_reg)
    reg                        proc;            // 윈도우 처리 중
    //=======================================================================
    // iteration count is 2's power, divisor = log2(iteration count)
    // iteration count is odd number, divisor = 0
    // (2 의 거듭제곱이 아닌 짝수도 default -> divisor = 0)
    //=======================================================================
        always @(*)
        begin
            divisor = {ITER_CNT{1'd0}};
            case(iter_reg)
                {16'b00000000}:  divisor = 4'd0;    // iter = 0
                {16'b00000010}:  divisor = 4'd1;    // iter = 2
                {16'b00000100}:  divisor = 4'd2;    // iter = 4
                {16'b00001000}:  divisor = 4'd3;    // iter = 8
                {16'b00010000}:  divisor = 4'd4;    // iter = 16
                {16'b00100000}:  divisor = 4'd5;    // iter = 32
                {16'b01000000}:  divisor = 4'd6;    // iter = 64
                {16'b10000000}:  divisor = 4'd7;    // iter = 128
                //{ITER_CNT{'d16}}: divisor = {ITER_CNT{1'd4}};
                default: divisor = {ITER_CNT{1'd0}};
            endcase
        end

        always @ (posedge clk or negedge rst_n)
        begin
            //=======================================================================
            // Async Reset Logic for avgpool unit
            //=======================================================================
            if(!rst_n)
            begin
                valid_out   <= 0;
                data_out    <= 0;
                sum         <= 0;
                iter_cnt    <= 0;
                iter_reg    <= 0;
                proc        <= 0;
            end

            else
            begin
            //=======================================================================
            // when enable is high and iteration count is 0,
            // set sum to data_in and iteration count to 1
            // (윈도우 첫 입력 : sum 초기화 + iter 래치)
            //=======================================================================
                if(enable && valid_in && (iter_cnt == 0))
                begin
                    sum        <= data_in;
                    iter_cnt   <= 1;
                    valid_out  <= 0;
                    proc       <= 1;
                    iter_reg   <= iter;
                end
            //=======================================================================
            // when enable is high and iteration count is less than iter,
            // add data_in to sum and increment iteration count
            // (나머지 입력 누적 - 윈도우 진행 중에는 enable 대신 proc 기준)
            //=======================================================================
                else if(proc && valid_in && (iter_cnt < iter_reg))
                begin
                    sum        <= sum + data_in;
                    iter_cnt   <= iter_cnt + 1;
                end
            //=======================================================================
            // when iteration count is equal to iter,
            // output is sum/iter when iter is odd number
            // output is sum >>> iter when iter is 2's power
            // (입력을 다 받음 : 평균 출력 후 대기 상태로)
            //=======================================================================
                else if(proc && iter_cnt == iter_reg)
                begin
                //=======================================================================
                // when iteration count is odd number, output is sum/iter ==> not implemented
                // when iteration count is 2's power, output is sum >>> clog2(iter)=divisor
                //=======================================================================
                    data_out <= (sum >>> divisor);       //need arangements (하위 WORD_W 비트만 저장, 포화 없음)
                    valid_out  <= 1;
                    iter_cnt   <= 0;
                    iter_reg   <= 0;
                    proc       <= 0;
                 end
                 // valid_out 펄스 내림
                 else if(valid_out)
                    valid_out <= 0;
            end
        end
endmodule
