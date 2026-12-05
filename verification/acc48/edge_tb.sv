`timescale 1ns/1ps
// 같은 입력 쌍을 반복해 MAC의 양·음수 반올림 경계와 16비트 출력 포화를 검사한다.
module edge_tb;
    // Clock and reset
    reg clk = 0;
    reg nrst = 0;

    // DUT inputs
    reg in_enable = 0;
    reg [15:0] iteration;
    reg signed [15:0] in_data, kernel_data, bias_data;

    // DUT outputs
    wire signed [15:0] out_data;
    wire last_input, out_enable;
    wire enable;

    // Check counters
    integer failures = 0;
    integer seen = 0;

    assign enable = 1;

    mac_accumulate #(.BITWIDTH(16),.BITWIDTH_MAC_ITERATION(16),.INPUT_FRAC_BITS(10)) dut(.*);

    always #5 clk=~clk;
    task test(input integer n,a,b,bias);longint signed sum,q; integer i,timeout;begin
        // 64비트 기준 합에서 바이어스의 소수점을 곱셈 결과에 맞추고, 정확히 절반이면 0에서 멀어지게 반올림한다.
        sum=a;sum=sum*b*n+bias*64'sd1024; q=sum<0 ? -((-sum+512)/1024) : (sum+512)/1024;
        // 기준값도 반올림한 뒤에 포화시킨다. 16비트로 먼저 자르면 오버플로가 반대 부호로 보인다.
        if(q>32767)q=32767; if(q< -32768)q=-32768;
        // 하강 에지에 입력을 놓고 n번 누적할 동안 유지한다.
        @(negedge clk); iteration=n; in_data=a;kernel_data=b;bias_data=bias;in_enable=1;
        repeat(n) @(negedge clk);in_enable=0;timeout=0;
        // 입력을 끈 뒤 24주기 안에 출력이 없으면 중단한다. 값 불일치는 누적해 마지막에 보고한다.
        while(out_enable!==1 && timeout<24)begin @(negedge clk);timeout++;end
        if(out_enable!==1)$fatal(1,"no output");seen++;
        // 하위 16비트를 4상태 비교하므로 결과의 X/Z도 불일치에 포함된다.
        if($signed(out_data)!==q[15:0])failures++;
        $display("EDGE n=%0d a=%0d b=%0d bias=%0d expected=%0d actual=%0d hex=%04h",n,a,b,bias,q,$signed(out_data),out_data);
    end endtask
    initial begin repeat(4) @(negedge clk);nrst=1;
        // ±511과 ±512로 반올림 문턱을 가르고, 바이어스를 양 끝값에 두어 반올림 뒤 포화도 확인한다.
        test(1,511,1,0); test(1,512,1,0);test(1,-511,1,0);test(1,-512,1,0);test(1,512,1,32767);test(1,-512,1,-32768);
        // 여러 극값 곱을 더했을 때 큰 양수·음수가 반대 부호로 뒤집히지 않고 포화되는지 본다.
        // 수치 불일치는 여기서 종료 코드를 바꾸지 않는다. run-acc48.ps1이 SUMMARY의 9건과 mismatches=0을 함께 확인한다.
        test(7,-32768,-32768,0);test(8,-32768,-32768,0);test(9,-32768,32767,0);$display("SUMMARY cases=%0d mismatches=%0d",seen,failures);$finish;end
endmodule
