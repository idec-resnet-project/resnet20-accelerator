`timescale 1ns/1ps
// Ordered-output scoreboard: allows differing latency, not dropped or extra data.
// Fixed config for each batch, all inputs accepted without ready/backpressure.
module tb_stream_v5;
 reg clk=0, rst_n=0; always #5 clk=~clk;
 reg me=0,re=0,le=0,pe=0,ge=0,iv=0;
 reg [15:0] mi=1,pi=4,gi=4;
 reg signed [15:0] a=0,b=0,c=0,s=0;
 wire jv,rv; wire signed [15:0] jd,rd;
 core j(clk,rst_n,me,mi,re,le,pe,pi,ge,gi,iv,a,b,c,jv,jd,s);
 core_ref r(clk,rst_n,me,mi,re,le,pe,pi,ge,gi,iv,a,b,c,rv,rd,s);
 integer jdata[0:2047],rdata[0:2047];
 integer jtime[0:2047],rtime[0:2047];
 integer jc=0,rc=0,cycle=0,first_input=-1,expected=0;
 integer mode,k,n,checks=0; integer first_delay,last_delay,span;
 always @(posedge clk) begin
  cycle=cycle+1;
  if(rst_n && iv && first_input<0) first_input=cycle;
  #1;
  if(rst_n) begin
   if(jv===1'b1) begin
    if(jc>=2048 || ^jd===1'bx) $fatal(1,"invalid JK output");
    jdata[jc]=$signed(jd); jtime[jc]=cycle; jc=jc+1;
   end else if(jv!==1'b0) $fatal(1,"unknown JK valid");
   if(rv===1'b1) begin
    if(rc>=2048 || ^rd===1'bx) $fatal(1,"invalid ref output");
    rdata[rc]=$signed(rd); rtime[rc]=cycle; rc=rc+1;
   end else if(rv!==1'b0) $fatal(1,"unknown ref valid");
  end
 end
 task automatic setup(input integer m);
 begin
  @(negedge clk); rst_n=0; iv=0;
  me=(m==1||m==2||m==6||m==7||m==8||m==9); re=(m==2||m==3||m==6||m==8||m==9); le=(m==2||m==4||m==6||m==8||m==9);
  pe=(m==5||m==6); ge=(m==7||m==8); mi=(m==9)?1:4; pi=4;gi=4;
  repeat(4) @(negedge clk); jc=0;rc=0;first_input=-1;rst_n=1;
  repeat(4) @(negedge clk);
 end endtask
 initial begin
  // Each mode is tested twice: continuous input, then deterministic bubbles.
  for(mode=0;mode<20;mode=mode+1) begin
   setup(mode%10);
   expected=128/(me?mi:1)/((pe||ge)?4:1);
   for(n=0;n<128;n=n+1) begin
    @(negedge clk); iv=1;
    a=((n*173+91)%2048)-1024; b=((n*113+53)%2048)-1024; c=((n*17)%127)-63;s=((n*19)%257)-128;
    // MAC requires contiguous valid samples within each accumulation window.
    // Insert bubbles between complete MAC windows, not inside them.
    if(mode>=10 && ((!me && n%7==2) ||
       (me && n%mi==mi-1 && (n/mi)%7==2))) begin
      @(negedge clk); iv=0;
    end
   end
   @(negedge clk); iv=0; repeat(100) @(negedge clk);
   if(jc!=expected || rc!=expected) $fatal(1,"mode=%0d count JK=%0d REF=%0d expected=%0d",mode,jc,rc,expected);
   for(k=0;k<expected;k=k+1) begin
    if(jdata[k]!==rdata[k]) $fatal(1,"mode=%0d index=%0d JK=%0d REF=%0d",mode,k,jdata[k],rdata[k]);
    checks=checks+1;
   end
   first_delay=jtime[0]-first_input; last_delay=jtime[jc-1]-first_input;span=jtime[jc-1]-jtime[0];
   $display("METRIC mode=%0d outputs=%0d first=%0d last=%0d span=%0d ref_first=%0d ref_last=%0d",mode,jc,first_delay,last_delay,span,rtime[0]-first_input,rtime[rc-1]-first_input);
  end
  $display("PASS tb_stream_v5: %0d ordered outputs",checks); $finish;
 end
 initial begin #1000000; $fatal(1,"timeout"); end
endmodule
