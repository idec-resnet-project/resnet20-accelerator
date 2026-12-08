`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: residual_data_capture
// Description:
//   residual(skip) 데이터를 MAC 결과와 정렬하는 FIFO
//   (MAC 은 결과가 입력보다 몇 클럭 늦게 나오므로, 윈도우마다 받은 residual 을
//    잠시 보관했다가 그 윈도우의 MAC 결과가 나오는 클럭에 꺼내 residual 덧셈에 넘겨줌)
//
//   * capture : MAC 윈도우의 "마지막 입력" 클럭에 residual_data (packed, PARALLEL_PC lane 전체) 를 잡음
//               -> 컨트롤러가 윈도우 입력 동안 유지하든 (RES_DRIVE 0/1),
//                  마지막 입력 클럭에만 주든 (RES_DRIVE 2) 모두 같은 값을 잡음
//   * push    : capture 다음 클럭에 FIFO 에 씀 (타이밍 분리용 1단)
//   * pop     : MAC valid_out (= residual 의 valid_in) 클럭에 꺼냄
//               -> residual_data_out 은 그 클럭에 MAC 결과와 같은 윈도우의 residual
//               [제약] pop 은 마지막 입력 캡처 edge 후 2 clk 이상 뒤여야 함 (1 clk 이면 FIFO 가 아직 비어 있음)
//                      현재 conv_top 은 8 clk (iter = 0 이면 7 clk)
//   * 동시에 FIFO 에 쌓이는 윈도우 수 <= DEPTH (push 대기 1단 포함 시 DEPTH+1 까지는 pop 과 겹치면 수용)
//     넘치면 overflow = 1 (sticky) - 현재 conv_top 최악 2
//   * 윈도우 마지막 입력 판단 (mac_v3 와 같은 규칙 : 첫 입력에서 iter 래치, iter 개, iter = 0 이면 1개)
//       첫 입력 : iter <= 1 이면 그 입력이 마지막, 아니면 남은 입력 수 (iter - 1) 를 tap_rem 에 저장
//       이후    : tap_rem == 1 이면 마지막, 아니면 tap_rem - 1
//     [가정] 한 윈도우의 입력은 valid 가 끊기지 않고 연속으로 들어옴
//            (mac_enable && mac_valid_in 이 0 인 클럭이 있으면 tap_busy 가 0 으로 돌아가
//             다음 입력을 새 윈도우의 첫 입력으로 봄 - mac_v3 는 중간에 끊겨도 카운트를 유지함)
//   * DEPTH : 동시에 진행 중인 윈도우 수 이상 (현재 최악 iter<=1, MAC_GAP 3 -> 2개) -> 4
//   * residual_enable 또는 mac_enable 이 0 이면 capture / pop 모두 하지 않음
//
// Revision:
// Revision 0.03 - 타이밍 개선 (tap_cnt -> fifo 경로 WNS 0.402 ns @100MHz)
//                 . 업카운터 + (iter-1) 비교  -> 다운카운터 + (== 1) 비교
//                 . 마지막 입력 판정과 FIFO write 사이에 레지스터 1단 (push_q / data_q)
// Revision 0.02 - MAC 출력 정렬용 FIFO 로 재작성 (push: 마지막 입력, pop: MAC valid_out)
// Revision 0.01 - File Created
//////////////////////////////////////////////////////////////////////////////////

module residual_data_capture
#(
    parameter integer WORD_W                     = 16,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,  // (미사용, conv_top 과 파라미터 모양 맞춤)
    parameter integer BITWIDTH_GAP_ITERATION     = 16,  // (미사용)
    // parallelism
    parameter integer PARALLEL_PC                = 1,   // lane 수 (FIFO 한 칸에 전 lane 을 packed 로 저장)
    parameter integer PARALLEL_PF                = 1,   // (미사용)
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

    input  wire [PARALLEL_PC*WORD_W-1:0]         residual_data,    // 컨트롤러가 주는 skip 데이터
    output wire [PARALLEL_PC*WORD_W-1:0]         residual_data_out,// MAC 결과와 정렬된 skip 데이터
    output wire                                  overflow          // push 시 FIFO full (디버그용, sticky)
);

    localparam integer IW = BITWIDTH_MAC_ITERATION;

    //=======================================================================
    // 윈도우 마지막 입력 판단 (다운카운터)
    //   tap_busy = 0 : 다음 입력이 윈도우 첫 입력
    //   tap_rem      : 지금 입력 이후 남은 입력 수 (tap_busy = 1 일 때 >= 1)
    //   tap_last     : 이번 입력이 윈도우 마지막 입력 (조합)
    //=======================================================================
    reg           tap_busy;
    reg  [IW-1:0] tap_rem;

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
                // 윈도우 첫 입력
                tap_busy <= !first_is_last;
                tap_rem  <= mac_iteration - 1'b1;
            end
            else
            begin
                // 윈도우 진행 중 : 남은 수 1 이면 이번이 마지막
                tap_busy <= !rem_is_one;
                tap_rem  <= tap_rem - 1'b1;
            end
        end
        else if (!(mac_valid_in&&mac_enable))
        begin
            // 입력이 끊기면 윈도우 종료로 간주
            tap_busy <= 1'b0;
           // tap_rem  <= {IW{1'b0}};
        end
    end

    //=======================================================================
    // capture -> push (1단)
    //   cap    : 이번 클럭이 윈도우 마지막 입력 -> residual_data 를 data_q 에 잡음
    //   push_q : 다음 클럭에 data_q 를 FIFO 에 씀
    //=======================================================================
    wire cap_en = mac_enable && residual_enable;
    wire cap    = cap_en && mac_valid_in && tap_last;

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

    //=======================================================================
    // FIFO (packed 그대로 저장)
    //   wp / rp : 쓰기 / 읽기 포인터, MSB 1비트를 더 두어 full / empty 구분
    //     empty : wp == rp
    //     full  : MSB 만 다르고 나머지 같음
    //   wr      : full 이어도 같은 클럭에 pop 이 있으면 씀
    //   출력은 rp 위치를 조합으로 바로 읽음 (first-word fall-through)
    //=======================================================================
    wire pop = cap_en && mac_valid_out;

    reg  [PARALLEL_PC*WORD_W-1:0] fifo [0:DEPTH-1];
    reg  [AW:0]                   wp;
    reg  [AW:0]                   rp;
    reg                           ovf;

    wire empty = (wp == rp);
    wire full  = (wp[AW] != rp[AW]) && (wp[AW-1:0] == rp[AW-1:0]);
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
            if (push_q && full && !pop) ovf <= 1'b1;        // 넘쳐서 버려짐 (sticky)
        end
    end

    always @(posedge clk)
    begin
        if (wr)
            fifo[wp[AW-1:0]] <= data_q;
    end

    // pop 클럭에 MAC 결과와 같은 윈도우의 residual (비어 있으면 0)
    assign residual_data_out = empty ? {(PARALLEL_PC*WORD_W){1'b0}} : fifo[rp[AW-1:0]];
    assign overflow          = ovf;

endmodule
