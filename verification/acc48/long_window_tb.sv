`timescale 1ns/1ps
// R6 adapter test; the independent reference sees only driven input words.
// 최장 누적 구간과 바로 뒤의 단일 입력 구간에서 MAC 결과가 독립 기준값과 순서대로 맞는지 검사한다.
module long_window_tb;
    // Clock and reset
    bit clk = 0;
    bit nrst = 0;

    // DUT inputs
    bit in_enable = 0;
    bit enable = 1;
    logic [15:0] iteration;
    logic signed [15:0] in_data, kernel_data, bias_data;

    // DUT outputs
    wire last_input, out_enable;
    wire signed [15:0] out_data;

    // Reference window state
    integer expect_word[0:7];
    integer windows = 0;
    integer checked = 0;
    integer taps = 0;
    integer stalls = 0;

    mac_accumulate #(.BITWIDTH(16),.BITWIDTH_MAC_ITERATION(16),.INPUT_FRAC_BITS(10)) dut(.*);

    always #5 clk=~clk;
    // 유효 출력마다 다음 기대값 하나를 소비한다. 예상보다 이른 출력, 미정 값, 수치 불일치는 즉시 실패다.
    // 상승 에지 뒤 1 ns에 샘플해 같은 에지에서 DUT가 갱신한 출력과 valid를 함께 읽는다.
    always @(posedge clk) begin #1; if(nrst && out_enable) begin
        if(checked>=windows || $isunknown(out_data) || $signed(out_data)!=expect_word[checked]) $fatal(1,"window %0d exp=%0d got=%0d",checked,expect_word[checked],$signed(out_data));
        $display("window %0d expected=%0d actual=%0d hex=%04h",checked,expect_word[checked],$signed(out_data),out_data); checked++;
    end end
    // mode 0/1: all extreme products, mode 2: near cancellation, mode 3/4: rounding ties.
    task automatic feed(input integer n,mode,b);longint signed sum,product,q;integer i,a,k;begin
        sum=b; sum=sum*1024;
        for(i=0;i<n;i++) begin
            // 긴 구간에는 빈 주기를 넣는다. 바이어스는 첫 입력 뒤 12345로 바꿔 다시 더하는 오류를 드러낸다.
            if (n>32 && i%997==315)begin @(negedge clk);in_enable=0;stalls++;end
            @(negedge clk); iteration=n;in_enable=1;bias_data=(i==0)?b:12345;
            case(mode) 0:begin a=-32768;k=-32768;end 1:begin a=-32768;k=32767;end
            // 앞의 65534개 큰 곱은 상쇄되고 끝 탭의 +512만 남는다. bias -2를 합한 -1536은 정확히 절반이라 -2로 반올림된다.
            2:begin a=(i==n-1)?1:32767;k=(i==n-1)?512:((i<n/2)?32767:-32767);end
            3:begin a=-512;k=1;end default:begin a=512;k=1;end endcase
            // product에 a부터 담아 64비트로 곱한다. 기대값은 DUT의 누산기가 아니라 실제로 보낸 탭으로 계산한다.
            in_data=a;kernel_data=k; product=a; product=product*k;sum+=product;taps++;
        end
        // 유효 입력으로 계산한 64비트 합을 반올림하고 16비트로 포화시켜 구간당 기대값 하나를 저장한다.
        q=(sum<0)?-((-sum+512)/1024):((sum+512)/1024);
        expect_word[windows]=(q>32767)?32767:((q< -32768)?-32768:q);windows++;
    end endtask
    initial begin
        // 포트 이름이나 로그 표기가 아니라 DUT 안 누산기와 출력 포트의 실제 비트 수를 확인한다.
        if($bits(dut.u_member.uut_mac.acc)!=48 || $bits(out_data)!=16) $fatal(1,"unexpected datapath width");
        // 65535회 누적에서 양·음 극값과 상쇄를 검사한 뒤, 한 번만 누적하는 구간으로 반올림·포화를 확인한다.
        repeat(4)@(negedge clk);nrst=1;feed(65535,0,32767);feed(65535,1,-32768);feed(65535,2,-2);
        // 창 사이에 리셋이나 빈 슬롯을 강제로 두지 않는다. 이전 창의 끝 탭 바로 뒤부터 새 bias와 탭 수가 적용돼야 한다.
        feed(1,3,0);feed(1,4,0);feed(1,4,32767);feed(1,3,-32768);
        // 마지막 출력까지 기다린 뒤 입력 196609쌍에서 출력이 정확히 7개 나왔는지 확인한다.
        @(negedge clk);in_enable=0;repeat(20)@(negedge clk);
        if(checked!=7 || windows!=7 || taps!=196609) $fatal(1,"output count");
        // 7개 창의 값·순서·개수를 확인한 결과다. bubbles는 여기서 출력하고 run-acc48.ps1이 198인지 대조한다.
        $display("PASS: width=48 output=16 windows=%0d taps=%0d bubbles=%0d",checked,taps,stalls);$finish;
    end
endmodule
