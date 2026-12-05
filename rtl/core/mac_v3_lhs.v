`timescale 1ns / 1ps
// 출력 한 점의 유효 탭만 곱해 48비트에 누산한다. 마지막 탭을 받은 에지에서 두 클럭 뒤에 최종 합이 유효하다.
module mac_v3 #(
    parameter integer WORD_W   = 16,
    // 단독 기본값은 33이다. R7의 mac_accumulate는 mac_packed를 통해 47을 넘기므로 실제 누산 폭은 [47:0] 48비트다.
    parameter integer ACC_W    = WORD_W*2+1,
    parameter integer ITER_CNT = 5,
    // 단독 기본값 8 대신 R7의 core가 어댑터를 통해 10을 넘긴다. 따라서 입력의 소수부는 10비트다.
    parameter integer Q_SCALE  = 8
)(
    input  wire                        clk,
    input  wire                        rst_n,
    input  wire                        enable,
    input  wire                        valid_in,
    input  wire        [ITER_CNT-1:0]  iter,
    input  wire signed [WORD_W-1:0]    fmap_in,
    input  wire signed [WORD_W-1:0]    weight_in,
    input  wire signed [WORD_W-1:0]    bias_in,

    output reg                         proc,
    output reg                         valid_out,
    output reg  signed [ACC_W:0]       data_out
);

    // 탭 카운터
    reg                       busy;
    // busy=1일 때 rem은 이번 탭을 포함해 아직 받아야 할 수다.
    reg  [ITER_CNT-1:0]       rem;
    wire                      take;
    wire                      first;
    wire                      first_last;
    wire                      rem_is_one;
    wire                      last;

    // 1단: 입력 등록
    reg                       v1, f1, l1, z1;
    reg  signed [WORD_W-1:0]  fmap;
    reg  signed [WORD_W-1:0]  weight;
    reg  signed [WORD_W-1:0]  bias1;

    // 2단: 곱
    reg                        v2, f2, l2, z2;
    reg  signed [WORD_W*2-1:0] multi;
    reg  signed [WORD_W-1:0]   bias2;

    // 3단: 누산
    reg  signed [ACC_W:0]     acc;
    wire signed [ACC_W:0]     bias_ext;
    wire signed [ACC_W:0]     base;
    wire signed [ACC_W:0]     sum;

    // enable과 valid_in이 모두 1일 때만 탭 하나를 소비한다. 공백에서는 진행 중인 창의 남은 수가 그대로다.
    assign take       = enable && valid_in;
    assign first      = !busy;
    // iter[0]을 제외한 비트가 모두 0이면 iter는 0 또는 1이다. 둘 다 첫 유효 입력에서 끝난다.
    assign first_last = ~|iter[ITER_CNT-1:1];
    // 폭을 맞춰 만든 이진수 1과 비교한다. 남은 탭이 하나면 지금 받을 탭이 마지막이다.
    assign rem_is_one = (rem == {{(ITER_CNT-1){1'b0}}, 1'b1});
    // 창을 시작할 때만 iter를 본다. 그 뒤에는 첫 탭에서 정한 rem을 따르므로 중간의 iter 값은 쓰지 않는다.
    assign last       = busy ? rem_is_one : first_last;

    // bias2의 부호 비트를 위로 복제하고 아래에 0을 10개 붙인다. Q5.10의 −512(−0.5)는 곱과 같은 스케일의 −524288이 된다.
    assign bias_ext   = {{(ACC_W+1-WORD_W-Q_SCALE){bias2[WORD_W-1]}}, bias2, {Q_SCALE{1'b0}}};
    // 첫 탭이면 이전 창의 합 대신 스케일을 맞춘 편향에서 시작한다. 이후 탭은 직전 누산값에서 이어간다.
    assign base       = f2 ? bias_ext : acc;
    // z2이면 곱을 건너뛴다. 아니면 32비트 signed 곱을 48비트로 부호 확장해 base와 더한다.
    assign sum        = z2 ? base : base + multi;

    always @(posedge clk) begin
        if (!rst_n) begin
            busy <= 1'b0;
            rem  <= {ITER_CNT{1'b0}};
        end else if (take) begin
            if (first) begin
                // 길이 0·1이면 busy를 세우지 않아 다음 유효 입력이 바로 다음 창의 첫 탭이 된다.
                busy <= !first_last;
                // 첫 탭을 뺀 수를 기록한다. iter=0이면 비트가 모두 1로 돌아가지만 busy=0이어서 rem을 읽지 않는다.
                rem  <= iter - 1'b1;
            end else begin
                // 마지막 탭을 받으면 busy를 내려 다음 창을 바로 받을 수 있다.
                busy <= !rem_is_one;
                // 첫 탭 이후에는 유효 탭마다 하나씩 줄인다. 공백은 이 분기에 들어오지 않는다.
                rem  <= rem - 1'b1;
            end
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            v1     <= 1'b0;
            f1     <= 1'b0;
            l1     <= 1'b0;
            z1     <= 1'b0;
            fmap   <= {WORD_W{1'b0}};
            weight <= {WORD_W{1'b0}};
            bias1  <= {WORD_W{1'b0}};
        end else begin
            // 에지 t에서 표본과 첫 탭·마지막 탭 표시를 함께 잡는다. take=0이면 v1=0이라 이 자리의 표시는 쓰이지 않는다.
            v1 <= take;
            f1 <= first;
            l1 <= last;
            // iter=0도 유효 입력 하나를 받아 창을 끝낸다. z1을 곱과 함께 보내 이 창은 편향만 출력하게 한다.
            z1 <= first && (iter == {ITER_CNT{1'b0}});
            if (take) begin
                fmap   <= fmap_in;
                weight <= weight_in;
                // 편향은 첫 유효 탭에서만 읽는다. 나머지 탭에 들어오는 bias_in은 이번 합에 더하지 않는다.
                if (first)
                    bias1 <= bias_in;
            end
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            v2    <= 1'b0;
            f2    <= 1'b0;
            l2    <= 1'b0;
            z2    <= 1'b0;
            multi <= {(WORD_W*2){1'b0}};
            bias2 <= {WORD_W{1'b0}};
        end else begin
            // t+1에는 앞 단의 유효·첫 탭·마지막 탭·편향 전용 표시가 모두 곱과 같은 자리에 온다.
            v2    <= v1;
            f2    <= f1;
            l2    <= l1;
            z2    <= z1;
            bias2 <= bias1;
            if (v1)
                // R7의 signed 16×16 곱은 32비트다. 양쪽 소수부가 10비트씩이므로 곱에는 소수부가 20비트 남는다.
                multi <= fmap * weight;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            acc       <= {(ACC_W+1){1'b0}};
            valid_out <= 1'b0;
            data_out  <= {(ACC_W+1){1'b0}};
        end else begin
            // t+2에 마지막 탭의 합만 valid_out으로 알린다. 중간 탭은 acc만 갱신한다.
            valid_out <= v2 && l2;
            if (v2) begin
                acc <= sum;
                if (l2)
                    // 마지막 곱이 이미 들어간 sum을 내보낸다. 이전 에지의 acc를 내보내면 한 탭이 빠진다.
                    data_out <= sum;
            end
        end
    end

    always @(*)
        // 탭 사이 공백은 busy가, 마지막 탭이 아직 다음 두 단에 있는 동안은 v1·v2가 처리 중임을 알린다.
        proc = busy | v1 | v2;
endmodule
