`timescale 1ns / 1ps
// R7의 48비트 합을 한 번만 반올림해 Q5.10으로 돌린 뒤, 16비트 범위를 벗어난 값은 가장 가까운 끝값으로 제한한다.
module post_mac #(
    parameter integer WORD_W  = 16,
    parameter integer ACC_W   = WORD_W*2+1,
    // 이 모듈만 쓸 때의 기본값은 8이다. R7에서는 mac_packed가 10을 넘겨 아래 반올림 상수가 511과 512가 된다.
    parameter integer Q_SCALE = 8
)(
    input  wire                      clk,
    input  wire                      rst_n,
    input  wire                      valid_in,
    input  wire signed [ACC_W:0]     data_in,
    output reg                       valid_out,
    output reg  signed [WORD_W-1:0]  data_out
);

    // 16비트에서 0 뒤에 1이 15개면 0x7FFF(+32767), 1 뒤에 0이 15개면 0x8000(−32768)이다.
    localparam signed [WORD_W-1:0] INT_MAX = {1'b0, {(WORD_W-1){1'b1}}};
    localparam signed [WORD_W-1:0] INT_MIN = {1'b1, {(WORD_W-1){1'b0}}};
    // 산술 우측 시프트는 음수를 내림하므로 음수에는 절반보다 1 작은 511을 더한다. (−512+511) >>> 10 = −1이다.
    localparam signed [Q_SCALE:0]  M_Q     = {1'b0, 1'b0, {(Q_SCALE-1){1'b1}}};
    // 0 이상에는 절반인 512를 더한다. +511은 0, +512는 +1로 가서 양쪽 모두 정확히 절반이면 0에서 멀어진다.
    localparam signed [Q_SCALE:0]  P_Q     = {1'b0, 1'b1, {(Q_SCALE-1){1'b0}}};

    reg signed [ACC_W+1:0]          data_ext;
    reg signed [Q_SCALE:0]          bias;
    reg                             proc;
    reg signed [ACC_W+1-Q_SCALE:0]  shifted;
    reg                             proc_done;
    reg                             sat_p;
    reg                             sat_n;
    reg        [WORD_W-1:0]         low;
    reg                             done;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_ext  <= 0;
            bias      <= 0;
            proc      <= 1'b0;
            shifted   <= 0;
            proc_done <= 1'b0;
            sat_p     <= 1'b0;
            sat_n     <= 1'b0;
            low       <= {WORD_W{1'b0}};
            done      <= 1'b0;
            data_out  <= {WORD_W{1'b0}};
            valid_out <= 1'b0;
        end else begin
            // 입력 에지 t에 proc와 합을 함께 잡는다. valid가 연속이면 뒤 단에는 서로 다른 출력점이 한 클럭 간격으로 흐른다.
            proc <= valid_in;
            if (valid_in) begin
                // 최상위 부호 비트를 한 번 더 붙인다. 48비트 합의 끝값에 반올림 상수를 더해도 가산 결과의 부호가 뒤집히지 않는다.
                data_ext <= {data_in[ACC_W], data_in};
                // 여기서 bias는 모델의 편향이 아니라 반올림 보정값이다. 합이 음수면 M_Q, 그 외에는 P_Q를 고른다.
                bias     <= data_in[ACC_W] ? M_Q : P_Q;
            end

            // t+1에는 직전 에지의 proc가 가리키는 합만 계산한다.
            proc_done <= proc;
            if (proc)
                // 보정한 signed 합을 10비트 산술 시프트해 소수 20비트에서 10비트로 돌아온다. 음수 −511은 (−511+511) >>> 10 = 0이다.
                shifted <= (data_ext + bias) >>> Q_SCALE;

            // t+2에는 반올림 결과를 아직 넓은 폭으로 검사한다. 먼저 아래 16비트로 자르면 넘친 값의 부호를 오판할 수 있다.
            done <= proc_done;
            if (proc_done) begin
                // +32767 자체는 유효하고 그보다 클 때만 양의 포화다.
                sat_p <= (shifted > INT_MAX);
                // −32768 자체는 유효하고 그보다 작을 때만 음의 포화다.
                sat_n <= (shifted < INT_MIN);
                // 범위 안에서 쓸 하위 16비트도 같은 에지에 저장한다.
                low   <= shifted[WORD_W-1:0];
            end

            // t+3에 done과 같은 표본의 포화값 또는 하위 16비트를 내보낸다. done=0이면 데이터는 유지되고 valid만 0이 된다.
            valid_out <= done;
            if (done) begin
                // 예를 들어 반올림한 저장 정수가 +32768이면 0x8000으로 감기지 않고 0x7FFF가 된다.
                if (sat_p)
                    data_out <= INT_MAX;
                // 음의 범위를 벗어나면 가장 작은 워드 0x8000을 고른다.
                else if (sat_n)
                    data_out <= INT_MIN;
                else
                    data_out <= low;
            end
        end
    end
endmodule
