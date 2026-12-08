`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: residual_unit
// Description:
//   ResNet 의 residual(skip) 덧셈 연산 코어 :  data_out = sat( data_in + data_skip )
//     data_in   : 메인 경로 데이터 (MAC 결과)
//     data_skip : skip 경로 데이터 (residual_data_capture FIFO 에서 정렬된 값)
//   덧셈은 1비트 넓게(WORD_W+1) 계산한 뒤 WORD_W 범위를 넘으면 INT_MAX / INT_MIN 으로 포화.
//
//   [파이프라인] 3단 (valid 는 proc -> done -> valid_out 으로 따라감)
//     Stage 1 : 입력 저장 (data_x, data_y)            -> proc
//     Stage 2 : 덧셈 (data_add = data_x + data_y)     -> done
//     Stage 3 : 포화 처리 -> data_out                 -> valid_out
//     => valid_in 후 3 clk 뒤에 valid_out (1 clk 펄스), 결과가 없는 클럭엔 data_out = 0
//
//   proc / done 은 residual_packed 에서 "파이프라인 처리 중" 판단(mux 선택)에 사용
//////////////////////////////////////////////////////////////////////////////////

module residual_unit
#(
    parameter integer WORD_W = 16               // 데이터 비트폭
)
(
    input  wire                     clk,
    input  wire                     rst_n,      // active-low, 비동기 리셋
    input  wire                     enable,     // residual 덧셈 사용
    input  wire                     valid_in,   // 입력 유효
    input  wire signed [WORD_W-1:0] data_in,    // 메인 경로 (MAC 결과)
    input  wire signed [WORD_W-1:0] data_skip,  // skip 경로 (residual)

    output reg                      done,       // Stage 2 유효 (덧셈 완료)
    output reg                      proc,       // Stage 1 유효 (입력 저장됨)
    output reg                      valid_out,  // 결과 유효
    output reg  signed [WORD_W-1:0] data_out    // 포화된 덧셈 결과
);

    // WORD_W 비트 포화 값
    localparam signed [WORD_W-1:0] INT_MAX = {1'b0, {(WORD_W-1){1'b1}}};
    localparam signed [WORD_W-1:0] INT_MIN = {1'b1, {(WORD_W-1){1'b0}}};

    // 같은 값을 WORD_W+1 비트로 표현 (data_add 와 비교용)
    localparam signed [WORD_W:0] SAT_MAX = {2'b00, {(WORD_W-1){1'b1}}};
    localparam signed [WORD_W:0] SAT_MIN = {2'b11, {(WORD_W-1){1'b0}}};

    reg signed [WORD_W-1:0] data_x;     // Stage 1 : 메인 경로
    reg signed [WORD_W-1:0] data_y;     // Stage 1 : skip 경로
    reg signed [WORD_W:0]   data_add;   // Stage 2 : 덧셈 결과 (오버플로 없도록 1비트 확장)
    //reg                     proc;
    //reg                     done;

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            data_x    <= {WORD_W{1'b0}};
            data_y    <= {WORD_W{1'b0}};
            data_add  <= {(WORD_W+1){1'b0}};
            data_out  <= {WORD_W{1'b0}};
            proc      <= 1'b0;
            done      <= 1'b0;
            valid_out <= 1'b0;

        end
        else
        begin
            // stage 1 : 입력 저장
            proc <= enable && valid_in;
            // data_y 는 enable 동안 매 클럭 갱신 (valid_in 클럭의 값이 실제로 사용됨)
            if(enable)
            begin
                data_y    <= data_skip;

            end
            if (enable && valid_in)
            begin
                data_x <= data_in;
                data_y <= data_skip;

            end


            // stage 2 : 덧셈
            done <= proc;
            if (proc)
            begin
                data_add <= data_x + data_y;
            end


            // stage 3 : 포화 (범위 밖이면 INT_MIN / INT_MAX, 아니면 하위 WORD_W 비트)
            valid_out <= done;
            if (done)
            begin
                if (data_add < SAT_MIN)
                    data_out <= INT_MIN;
                else if (data_add > SAT_MAX)
                    data_out <= INT_MAX;
                else
                    data_out <= data_add[WORD_W-1:0];
            end

            else
            begin
                data_out <= {WORD_W{1'b0}};     // 결과 없는 클럭은 0
            end
        end
    end
endmodule
