//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/11/10 14:07:48
// Design Name:
// Module Name: conv_valid_dcd
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//   conv_top valid 체인 디코더
//   처리 순서 : MAC -> RES -> ReLU -> POOL(MAXPOOL / GAP)
//
//   각 블록의 enable 에 따라 "다음 블록에 줄 valid" 를 골라 이어 붙인다.
//     블록 켜짐 (enable = 1) : 그 블록이 낸 valid_out 을 다음 블록의 valid_in 으로
//     블록 꺼짐 (enable = 0) : 앞 단 valid 를 1 clk 지연한 값(byp_*)을 다음 블록의 valid_in 으로
//   마지막 POOL 단의 valid 가 체인 최종 valid_out 이 된다.
//
//     in_valid ─> [MAC] ─v_mac─> [RES] ─v_res─> [ReLU] ─v_relu─> [POOL] ─v_pool─> valid_out
//
//   * valid 는 lane 0 기준 (모든 lane 이 같은 타이밍으로 동작한다고 가정)
//
// Dependencies:
//
// Revision:
// Revision 0.02 - valid_in 연결 순서를 MAC -> RES -> ReLU -> POOL 로 수정
//               - 꺼진 블록의 valid 를 레지스터 1단 지연 (data 와 정렬)
// Revision 0.01 - File Created
// Additional Comments:
//   꺼진 블록 (enable = 0) 은 packed 모듈 안에서 data 만 출력 레지스터 1단을 통과한다
//   (data_out <= mux(data_in)). valid 를 조합으로 바로 넘기면 data 가 valid 보다
//   꺼진 블록 수만큼 늦어지므로, 꺼진 블록의 valid 도 byp_* 레지스터로 1클럭 늦춘다.
//////////////////////////////////////////////////////////////////////////////////

module conv_valid_dcd
(
    input  wire clk,
    input  wire nrst,                   // active-low, 비동기 리셋

    // 레지스터된 enable
    input  wire mac_enable,
    input  wire relu_enable,
    input  wire residual_enable,
    input  wire pooling_enable,         // max pooling
    input  wire gap_enable,             // global average pooling

    // 체인 입력 valid
    input  wire in_valid,

    // 각 모듈 valid_out
    input  wire mac_valid_out,
    input  wire relu_valid_out,
    input  wire residual_valid_out,
    input  wire pooling_valid_out,

    // 각 모듈 valid_in
    output wire mac_valid_in,
    output wire relu_valid_in,
    output wire residual_valid_in,
    output wire pooling_valid_in,

    // 체인 최종 valid
    output wire valid_out
);

    //=======================================================================
    // 꺼진 블록의 valid : 앞 단 valid 를 1클럭 지연 (data 출력 레지스터 1단과 정렬)
    //   v_* : 각 블록 "출력" 쪽 valid (켜져 있으면 블록 valid_out, 꺼져 있으면 byp_*)
    //=======================================================================
    reg byp_mac;
    reg byp_res;
    reg byp_relu;
    reg byp_pool;

    wire v_mac  = mac_enable                     ? mac_valid_out      : byp_mac;
    wire v_res  = residual_enable                ? residual_valid_out : byp_res;
    wire v_relu = relu_enable                    ? relu_valid_out     : byp_relu;
    wire v_pool = (pooling_enable || gap_enable) ? pooling_valid_out  : byp_pool;

    always @(posedge clk or negedge nrst)
    begin
        if (!nrst)
        begin
            byp_mac  <= 1'b0;
            byp_res  <= 1'b0;
            byp_relu <= 1'b0;
            byp_pool <= 1'b0;
        end
        else
        begin
            byp_mac  <= in_valid;   // MAC  꺼짐 : 입력 valid 1 clk 지연
            byp_res  <= v_mac;      // RES  꺼짐 : MAC 단 valid 1 clk 지연
            byp_relu <= v_res;      // ReLU 꺼짐 : RES 단 valid 1 clk 지연
            byp_pool <= v_relu;     // POOL 꺼짐 : ReLU 단 valid 1 clk 지연
        end
    end

    //=======================================================================
    // 각 모듈 valid_in = 바로 앞 단의 valid  (MAC -> RES -> ReLU -> POOL)
    //=======================================================================
    assign mac_valid_in      = in_valid;
    assign residual_valid_in = v_mac;
    assign relu_valid_in     = v_res;
    assign pooling_valid_in  = v_relu;
    assign valid_out         = v_pool;

endmodule
