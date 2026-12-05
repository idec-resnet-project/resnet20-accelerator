// 입력 쪽 마지막 탭을 코어에 알리고, MAC을 쓰지 않는 명령은 유효 데이터만 한 번 등록해 넘긴다.
module mac_accumulate #(
    parameter integer BITWIDTH               = 16,
    parameter integer BITWIDTH_MAC_ITERATION = 16,
    parameter integer INPUT_FRAC_BITS        = 10
)(
    input  wire                               clk, nrst, enable,
    input  wire [BITWIDTH_MAC_ITERATION-1:0]  iteration,
    input  wire                               in_enable,
    input  wire signed [BITWIDTH-1:0]         in_data, kernel_data, bias_data,
    output wire                               last_input, out_enable,
    output wire signed [BITWIDTH-1:0]         out_data
);

    // remaining은 다음 유효 탭을 받기 직전에 남은 개수다. 0이면 새 출력점을 시작한다.
    reg  [BITWIDTH_MAC_ITERATION-1:0] remaining;
    wire                              take;

    reg                               bypass_valid;
    reg  signed [BITWIDTH-1:0]        bypass_data;

    wire                              member_valid;
    wire signed [BITWIDTH-1:0]        member_data;

    // MAC을 켜고 유효 입력을 받은 에지만 센다. 공백은 탭 수를 줄이지 않는다.
    assign take       = enable && in_enable;
    // 첫 탭은 iteration이 0 또는 1이면 곧 마지막이다. 진행 중에는 남은 수가 1인 탭이 마지막이다.
    assign last_input = take && (remaining == 0 ? iteration <= 1 : remaining == 1);
    // 명령 설정은 이전 결과가 모두 나간 뒤 바뀐다. 두 경로 중 실제로 나온 결과만 다음 단에 알린다.
    assign out_enable = member_valid || bypass_valid;
    // 우회 valid가 선 칸만 원래 입력을 쓰고, 나머지는 MAC 결과를 내보낸다. valid가 0인 데이터는 읽지 않는다.
    assign out_data   = bypass_valid ? bypass_data : member_data;

    always @(posedge clk or negedge nrst) begin
        if (!nrst)
            remaining <= 0;
        else if (take)
            // 진행 중이면 방금 받은 한 탭을 뺀다. 첫 탭이면 아래에서 나머지 탭 수를 새로 적는다.
            remaining <= remaining != 0 ? remaining - 1'b1 :
                         // 첫 층의 27탭은 첫 입력 뒤 26개가 남는다. 0·1탭 설정은 이 한 칸으로 끝나 0을 유지한다.
                         iteration > 1 ? iteration - 1'b1 : 0;
    end

    // ACC_W는 폭이 아니라 최상위 비트 번호다. R7에서는 2×16+16−1=47이므로 [47:0]에 곱을 누산한다.
    mac_packed #(
        .WORD_W   (BITWIDTH),
        .ACC_W    (2*BITWIDTH+BITWIDTH_MAC_ITERATION-1),
        .ITER_CNT (BITWIDTH_MAC_ITERATION),
        .Q_SCALE  (INPUT_FRAC_BITS)
    ) u_member (
        .clk       (clk),
        .rst_n     (nrst),
        .enable    (enable),
        .valid_in  (in_enable),
        .iter      (iteration),
        .fmap_in   (in_data),
        .weight_in (kernel_data),
        .bias_in   (bias_data),
        .valid_out (member_valid),
        .data_out  (member_data)
    );

    always @(posedge clk or negedge nrst) begin
        if (!nrst)
            bypass_valid <= 0;
        // MAC을 끈 명령은 후처리 valid가 나오지 않는다. 입력을 등록하는 같은 에지에 우회 valid를 만든다.
        else
            bypass_valid <= !enable && in_enable;
    end

    always @(posedge clk) begin
        if (!enable && in_enable)
            bypass_data <= in_data;
    end
endmodule
