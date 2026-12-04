// Controller sideband and bypass only. The complete arithmetic path is u_member.
// MAC 연산부를 코어에 연결하고, 입력 쪽 마지막 탭 표시와 비활성 시 우회를 맡는다.
module mac_accumulate #(
    parameter integer BITWIDTH = 16,
    parameter integer BITWIDTH_MAC_ITERATION = 16,
    parameter integer INPUT_FRAC_BITS = 10
)(
    input wire clk, nrst, enable,
    input wire [BITWIDTH_MAC_ITERATION-1:0] iteration,
    input wire in_enable,
    input wire signed [BITWIDTH-1:0] in_data, kernel_data, bias_data,
    output wire last_input, out_enable,
    output wire signed [BITWIDTH-1:0] out_data
);
    // The donor does not export its input-side terminal-tap signal.
    reg [BITWIDTH_MAC_ITERATION-1:0] remaining;
    // 곱셈에 쓰는 탭만 세므로 입력 공백이 있어도 마지막 탭을 정확히 표시한다.
    wire take = enable && in_enable;
    assign last_input = take && (remaining == 0 ? iteration <= 1 : remaining == 1);
    always @(posedge clk or negedge nrst)
        if (!nrst) remaining <= 0;
        else if (take)
            remaining <= remaining != 0 ? remaining - 1'b1 :
                         iteration > 1 ? iteration - 1'b1 : 0;

    wire member_valid;
    wire signed [BITWIDTH-1:0] member_data;
    mac_packed #(.WORD_W(BITWIDTH), .ACC_W(2*BITWIDTH+BITWIDTH_MAC_ITERATION-1), .ITER_CNT(BITWIDTH_MAC_ITERATION), .Q_SCALE(INPUT_FRAC_BITS)) u_member (
        .clk(clk), .rst_n(nrst), .enable(enable), .valid_in(in_enable), .iter(iteration),
        .fmap_in(in_data), .weight_in(kernel_data), .bias_in(bias_data),
        .valid_out(member_valid), .data_out(member_data)
    );

    // mac_packed has no bypass-valid token; the host also runs ReLU/pool without MAC.
    // Configuration remains stable until the host drains the preceding command.
    // MAC을 끄면 유효 입력을 한 클럭 지연해 내보낸다. 이때 출력 valid는 연산부가 아닌 우회 경로에서 만든다.
    reg bypass_valid;
    reg signed [BITWIDTH-1:0] bypass_data;
    always @(posedge clk or negedge nrst)
        if (!nrst) bypass_valid <= 0;
        else bypass_valid <= !enable && in_enable;
    always @(posedge clk) if (!enable && in_enable) bypass_data <= in_data;
    assign out_enable = member_valid || bypass_valid;
    assign out_data = bypass_valid ? bypass_data : member_data;
endmodule
