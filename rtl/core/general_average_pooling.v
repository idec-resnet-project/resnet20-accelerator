// 채널 안의 유효 표본을 더한 뒤 개수로 나눈다. 절반은 0에서 먼 쪽으로 반올림하고 부호는 마지막에 되돌린다.
module general_average_pooling #(
    parameter integer BITWIDTH               = 16,
    parameter integer BITWIDTH_GAP_ITERATION = 16
)(
    input  wire                              clk,
    input  wire                              nrst,
    input  wire                              enable,
    input  wire [BITWIDTH_GAP_ITERATION-1:0] iteration,
    input  wire                              in_enable,
    input  wire signed [BITWIDTH-1:0]        in_data,
    output reg                               out_enable,
    output reg  signed [BITWIDTH-1:0]        out_data
);

    localparam integer I = BITWIDTH_GAP_ITERATION;
    // 16비트 표본과 16비트 개수라면 합은 signed 32비트로 받는다. 합을 내는 동안 Q5.10의 소수점 위치는 바뀌지 않는다.
    localparam integer W = BITWIDTH + I;

    // 창 누적
    reg  signed [W-1:0]  accumulator;
    reg         [I-1:0]  position;
    wire                 last;
    wire signed [W-1:0]  sample_ext;
    wire signed [W-1:0]  total;

    // 나눗셈 전처리 단
    reg  signed [W-1:0]  window_sum;
    reg         [W-1:0]  magnitude, numerator;
    reg         [I-1:0]  sum_den, mag_den, num_den;
    reg                  mag_negative, num_negative;

    // 비트 직렬 나눗셈 단 연결
    wire        [I-1:0]        rem_stage  [0:BITWIDTH-1], den_stage [0:BITWIDTH-1];
    wire        [BITWIDTH-1:0] bits_stage [0:BITWIDTH];
    wire                       neg_stage  [0:BITWIDTH];
    genvar b;

    // 출력 valid 지연선
    reg         [BITWIDTH+2:0] valid_pipe;

    // position은 1부터 센다. 8×8 GAP에서는 64번째 유효 표본이 마지막이고, 우회할 때는 표본마다 마지막이다.
    assign last       = !enable || position == iteration;
    // signed 표본을 W비트로 넓히면 상위 비트를 부호로 채운다. 예: 16비트 0xFE00(−512)은 32비트 0xFFFFFE00이다.
    assign sample_ext = in_data;
    // 아직 등록하지 않은 현재 표본까지 더한 값이다. 마지막 표본에서 accumulator만 읽으면 한 개가 빠진다.
    assign total      = accumulator + sample_ext;

    // 상위 I비트가 첫 나머지다. 평균의 크기는 표본 범위 안이라 몫은 BITWIDTH비트면 되고 이 나머지는 분모보다 작다.
    assign rem_stage[0]  = numerator[W-1:BITWIDTH];
    // 아래 16비트에는 아직 읽지 않은 분자 비트가 있다. 한 비트씩 꺼낸 빈 자리에 몫 비트를 채운다.
    assign bits_stage[0] = numerator[BITWIDTH-1:0];
    assign den_stage[0]  = num_den;
    assign neg_stage[0]  = num_negative;

    always @(posedge clk) begin
        if (!nrst) begin
            accumulator <= 0;
            position    <= 1;
        // 입력 공백은 창에 넣지 않는다. 다음 valid가 올 때까지 합과 위치가 모두 멈춘다.
        end else if (in_enable) begin
            // 마지막이면 total은 아래 window_sum이 받고 누산기는 다음 창을 위해 0으로 돌아간다.
            accumulator <= last ? 0 : total;
            // 같은 에지에 위치도 1로 되돌린다. 창 중간이면 지금 받은 한 개만큼 올린다.
            position    <= last ? 1 : position + 1'b1;
        end
    end

    always @(posedge clk) begin
        // 창 끝 에지 t에 마지막 표본을 포함한 합을 잡는다. 우회는 누적합 대신 지금 들어온 표본 하나를 쓴다.
        window_sum   <= enable ? total : sample_ext;
        // 분모는 켰을 때 양수인 창 길이, 껐을 때 1이다. 우회도 아래 나눗셈 파이프를 그대로 지난다.
        sum_den      <= enable ? iteration : 1;
        // t+1에 음수 합만 2의 보수로 뒤집어 부호 없는 크기를 만든다. 나눗셈 회로는 크기만 비교한다.
        magnitude    <= window_sum[W-1] ? -window_sum : window_sum;
        // 절댓값에서 사라진 부호와 같은 창의 분모를 크기와 함께 한 단씩 보낸다.
        mag_negative <= window_sum[W-1];
        mag_den      <= sum_den;
        // t+2에 |합|+⌊분모/2⌋를 만든다. 분모 64이면 32를 더하므로 합 −32는 크기 몫 1, 부호 복원 뒤 −1이다.
        numerator    <= magnitude + (mag_den >> 1);
        num_den      <= mag_den;
        num_negative <= mag_negative;
    end

    // generate는 여러 번 도는 카운터가 아니다. R7에서는 몫을 한 비트씩 판정하는 레지스터 단 16개를 직렬로 만든다.
    generate for (b = 0; b < BITWIDTH; b = b + 1) begin : quotient_bit
        wire [I:0]          shifted;
        wire                borrow;
        reg  [BITWIDTH-1:0] q;
        reg                 negative;

        // 직전 나머지를 왼쪽으로 한 칸 밀고 다음 분자 비트를 붙인다. 새 후보는 0 이상, 분모의 두 배 미만이다.
        assign shifted         = {rem_stage[b], bits_stage[b][BITWIDTH-1]};
        assign bits_stage[b+1] = q;
        assign neg_stage[b+1]  = negative;

        if (b < BITWIDTH-1) begin : next_trial
            wire [I:0]   diff;
            reg  [I-1:0] r, d;

            // 후보에서 분모를 뺀다. 맨 위 diff[I]가 1이면 뺄 수 없었다는 뜻(borrow)이고 이번 몫 비트는 0이다.
            assign diff           = shifted - {1'b0, den_stage[b]};
            assign borrow         = diff[I];
            assign rem_stage[b+1] = r;
            assign den_stage[b+1] = d;

            always @(posedge clk) begin
                // 빌림이 있으면 빼기 전 후보를, 없으면 차를 다음 나머지로 보낸다. 선택된 값은 다시 분모보다 작다.
                r <= diff[I] ? shifted[I-1:0] : diff[I-1:0];
                // 다른 창이 뒤따라와도 섞이지 않게 분모도 같은 레지스터 단을 거친다.
                d <= den_stage[b];
            end
        end else begin : last_trial
            // 마지막 단은 나머지를 넘기지 않는다. 하위 I비트끼리 뺄 때의 빌림과 후보의 상위 비트를 XOR하면 전체 차의 부호 비트만 얻는다.
            assign borrow = shifted[I] ^ (shifted[I-1:0] < den_stage[b]);
        end

        always @(posedge clk) begin
            // 읽은 비트 하나를 밀어내고 !borrow를 맨 아래에 붙인다. 분모를 뺐으면 1, 못 뺐으면 0이어서 16단 뒤에는 몫만 남는다.
            q        <= (bits_stage[b] << 1) | {{(BITWIDTH-1){1'b0}}, !borrow};
            // 몫 비트가 한 단 이동할 때마다 원래 합의 부호도 같이 이동한다.
            negative <= neg_stage[b];
        end
    end endgenerate

    always @(posedge clk) begin
        if (!nrst) begin
            valid_pipe <= 0;
            out_enable <= 0;
            out_data   <= 0;
        end else begin
            // 입력을 받은 창 끝만 1을 밀어 넣는다. 나머지 클럭에도 연산은 흐르지만 해당 몫은 유효하지 않다.
            valid_pipe <= {valid_pipe[BITWIDTH+1:0], in_enable && last};
            // 마지막 표본을 받은 에지 t에서 t+BITWIDTH+3, R7에서는 t+19에 out_enable과 결과가 함께 나온다.
            out_enable <= valid_pipe[BITWIDTH+2];
            if (valid_pipe[BITWIDTH+2])
                // 유효한 몫에만 원래 부호를 되돌린다. 분모 1인 우회도 같은 t+19에 입력 표본이 그대로 나온다.
                out_data <= neg_stage[BITWIDTH] ? -bits_stage[BITWIDTH] : bits_stage[BITWIDTH];
        end
    end
endmodule
