// 기존 yjw RTL 재사용 (연산 로직 유지).
// MAC 결과와 skip 데이터 정렬용 FIFO
`timescale 1ns / 1ps
// 마지막 MAC 입력에서 capture, 다음 클럭에 FIFO write
// MAC valid_out에서 pop (capture 후 최소 2클럭)
// DEPTH는 동시 진행 윈도우 수 이상, overflow는 sticky

module residual_data_capture
#(
    parameter integer WORD_W                     = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    // parallelism
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1,
    // FIFO
    parameter integer DEPTH                      = 4,     // 2^n
    parameter integer AW                         = 2      // log2(DEPTH)
)
(
    input  wire                                  clk,
    input  wire                                  nrst,

    input  wire                                  mac_enable,       // 레지스터된 enable
    input  wire                                  residual_enable,  // 레지스터된 enable
    input  wire                                  mac_valid_in,     // MAC 입력 valid (in_enable)
    input  wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,    // 윈도우 첫 입력에서 래치
    input  wire                                  mac_valid_out,    // MAC 결과 valid (pop)

    input  wire [PARALLEL_PC*WORD_W-1:0]         residual_data,
    output wire [PARALLEL_PC*WORD_W-1:0]         residual_data_out,
    output wire                                  overflow          // push 시 FIFO full (디버그용, sticky)
);

    localparam integer IW = BITWIDTH_MAC_ITERATION;

    // 윈도우 마지막 입력 판단 (다운카운터)
    //   tap_busy = 0 : 다음 입력이 윈도우 첫 입력
    //   tap_rem      : 지금 입력 이후 남은 입력 수 (tap_busy = 1 일 때 >= 1)

    reg           tap_busy;
    reg  [IW-1:0] tap_rem;

    // MAC과 동일한 윈도우 경계 판단
    wire          first_is_last = ~|mac_iteration[IW-1:1];          // iter <= 1 (iter = 0 이면 입력 1개)
    wire          rem_is_one    = (tap_rem == {{(IW-1){1'b0}}, 1'b1});
    wire          tap_last      = tap_busy ? rem_is_one : first_is_last;

    always @(posedge clk or negedge nrst)
    begin
        if (!nrst)
        begin
            tap_busy <= 1'b0;
            tap_rem  <= {IW{1'b0}};
        end
        else if (mac_enable && mac_valid_in)
        begin
            if (!tap_busy)
            begin
                tap_busy <= !first_is_last;
                tap_rem  <= mac_iteration - 1'b1;
            end
            else
            begin
                tap_busy <= !rem_is_one;
                tap_rem  <= tap_rem - 1'b1;
            end
        end
        else if (!(mac_valid_in&&mac_enable))
        begin
            tap_busy <= 1'b0;
           // tap_rem  <= {IW{1'b0}};
        end
    end

    // capture -> push (1단)

    // MAC과 Residual 활성 시 skip 저장
    wire cap_en = mac_enable && residual_enable;
    wire cap    = cap_en && mac_valid_in && tap_last;

    // 캡처와 FIFO 쓰기 사이 1클럭 등록
    reg                           push_q;
    reg  [PARALLEL_PC*WORD_W-1:0] data_q;

    always @(posedge clk or negedge nrst)
    begin
        if (!nrst)
            push_q <= 1'b0;
        else
            push_q <= cap;
    end

    always @(posedge clk)
    begin
        if (cap)
            data_q <= residual_data;
    end

    // FIFO (packed 그대로 저장)

    wire pop = cap_en && mac_valid_out;

    reg  [PARALLEL_PC*WORD_W-1:0] fifo [0:DEPTH-1];
    reg  [AW:0]                   wp;
    reg  [AW:0]                   rp;
    reg                           ovf;

    // 포인터로 FIFO empty/full 판단
    wire empty = (wp == rp);
    wire full  = (wp[AW] != rp[AW]) && (wp[AW-1:0] == rp[AW-1:0]);
    // full 상태에서도 동시 pop 시 쓰기 허용
    wire wr    = push_q && (!full || pop);

    always @(posedge clk or negedge nrst)
    begin
        if (!nrst)
        begin
            wp  <= {(AW+1){1'b0}};
            rp  <= {(AW+1){1'b0}};
            ovf <= 1'b0;
        end
        else
        begin
            if (wr)                     wp  <= wp + 1'b1;
            if (pop && !empty)          rp  <= rp + 1'b1;
            if (push_q && full && !pop) ovf <= 1'b1;
        end
    end

    always @(posedge clk)
    begin
        if (wr)
            fifo[wp[AW-1:0]] <= data_q;
    end

    // pop 클럭에 MAC 결과와 같은 윈도우의 residual_jk (비어 있으면 0)
    // 읽기 위치 출력 및 sticky overflow
    assign residual_data_out = empty ? {(PARALLEL_PC*WORD_W){1'b0}} : fifo[rp[AW-1:0]];
    assign overflow          = ovf;

endmodule