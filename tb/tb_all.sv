`timescale 1ns/1ps
module tb_all;
reg clk=0, rst_n=0;
always #5 clk=~clk;
reg en=0, v=0;
reg [15:0] iter=1;
reg signed [15:0] a=0,b=0,c=0;
reg signed [33:0] q=0;
wire signed [15:0] qj,qr;
quantizer_jk q0(q,qj); requantize_ref q1(q,qr);
reg me=0,re=0,le=0,pe=0,ge=0;
reg [15:0] mi=1,pi=4,gi=4;
reg cv=0;
reg signed [15:0] ca=0,cb=0,cc=0,cs=0;
wire macv,macr; wire signed [15:0] macd,macrd;
mac mac0(clk,rst_n,en,v,iter,a,b,c,macv,macd); mac_ref mac1(clk,rst_n,en,v,iter,a,b,c,macr,macrd);
wire maxpoolv,maxpoolr; wire signed [15:0] maxpoold,maxpoolrd;
maxpool_jk #(.ITER_CNT(16)) maxpool0(clk,rst_n,en,v,iter,a,maxpoolv,maxpoold); pooling_ref #(.ITER_CNT(16)) maxpool1(clk,rst_n,en,v,iter,a,maxpoolr,maxpoolrd);
wire avgpoolv,avgpoolr; wire signed [15:0] avgpoold,avgpoolrd;
avgpool_jk #(.ITER_CNT(16)) avgpool0(clk,rst_n,en,v,iter,a,avgpoolv,avgpoold); gap_ref #(.ITER_CNT(16)) avgpool1(clk,rst_n,en,v,iter,a,avgpoolr,avgpoolrd);
wire gapv,gapr; wire signed [15:0] gapd,gaprd;
gap_jk #(.ITER_CNT(16)) gap0(clk,rst_n,en,v,iter,a,gapv,gapd); gap_ref #(.ITER_CNT(16)) gap1(clk,rst_n,en,v,iter,a,gapr,gaprd);
wire convv,convr; wire signed [15:0] convd,convrd;
conv_jk conv0(clk,rst_n,en,v,iter,a,b,c,convv,convd); mac_ref conv1(clk,rst_n,en,v,iter,a,b,c,convr,convrd);
wire poolingv,poolingr; wire signed [15:0] poolingd,poolingrd;
pooling_jk pooling0(clk,rst_n,ge,pe,v,iter,iter,a,poolingv,poolingd); pooling_packed_ref pooling1(clk,rst_n,ge,pe,v,iter,iter,a,poolingr,poolingrd);
wire corev,corer; wire signed [15:0] cored,corerd;
core core0(clk,rst_n,me,mi,re,le,pe,pi,ge,gi,cv,ca,cb,cc,corev,cored,cs); core_ref core1(clk,rst_n,me,mi,re,le,pe,pi,ge,gi,cv,ca,cb,cc,corer,corerd,cs);
integer checks=0, outputs=0;
integer i,k,mode,n;
integer expected[0:15]; integer er=0,ew=0;
reg golden=0;
always @(posedge clk) begin
 #1;
 if(rst_n) begin
  if(qj !== qr) $fatal(1,"quantizer mismatch q=%0d got=%0d ref=%0d",q,qj,qr);
  if ({macv,macd} !== {macr,macrd}) $fatal(1,"mac mismatch t=%0t got=%0d ref=%0d valid=%b/%b",$time,macd,macrd,macv,macr);
  if ({maxpoolv,maxpoold} !== {maxpoolr,maxpoolrd}) $fatal(1,"maxpool mismatch t=%0t got=%0d ref=%0d valid=%b/%b",$time,maxpoold,maxpoolrd,maxpoolv,maxpoolr);
  if ({avgpoolv,avgpoold} !== {avgpoolr,avgpoolrd}) $fatal(1,"avgpool mismatch t=%0t got=%0d ref=%0d valid=%b/%b",$time,avgpoold,avgpoolrd,avgpoolv,avgpoolr);
  if ({gapv,gapd} !== {gapr,gaprd}) $fatal(1,"gap mismatch t=%0t got=%0d ref=%0d valid=%b/%b",$time,gapd,gaprd,gapv,gapr);
  if ({convv,convd} !== {convr,convrd}) $fatal(1,"conv mismatch t=%0t got=%0d ref=%0d valid=%b/%b",$time,convd,convrd,convv,convr);
  if ({poolingv,poolingd} !== {poolingr,poolingrd}) $fatal(1,"pooling mismatch t=%0t got=%0d ref=%0d valid=%b/%b",$time,poolingd,poolingrd,poolingv,poolingr);
  if ({corev,cored} !== {corer,corerd}) $fatal(1,"core mismatch t=%0t got=%0d ref=%0d valid=%b/%b",$time,cored,corerd,corev,corer);
  checks=checks+1;
  if(corev) begin
   outputs=outputs+1;
   if(golden) begin
    if(er>=ew || $signed(cored)!==expected[er]) $fatal(1,"golden core mismatch got=%0d expected=%0d",cored,expected[er]);
    er=er+1;
   end
  end
 end
end
task automatic reset_core;
 begin
  @(negedge clk); rst_n=0; cv=0; v=0;
  repeat(3) @(negedge clk); rst_n=1;
  repeat(3) @(negedge clk);
 end
endtask
task automatic tap(input integer x,w,bias,skip);
 begin @(negedge clk); cv=1; ca=x; cb=w; cc=bias; cs=skip; end
endtask
task automatic drain;
 begin @(negedge clk); cv=0; v=0; repeat(24) @(negedge clk); end
endtask
initial begin
 reset_core();
 // Quantizer boundaries + randomized standalone comparisons. Window sizes are power of two.
 for(i=0;i<10000;i=i+1) begin
  @(negedge clk); en=$urandom_range(0,1); v=$urandom_range(0,1);
  iter=1 << $urandom_range(0,4); a=$random; b=$random; c=$random;
  q={$random,$random}; pe=0; ge=0;
  if(i<4096) q=i-2048;
 end
 drain();
 // Continuous windows, gaps, and zero iteration MAC windows.
 for(k=0;k<5;k=k+1) begin
  reset_core();
  for(i=0;i<64;i=i+1) begin
   @(negedge clk); en=1; v=1; iter=(k==0)?0:(1<<(k-1)); a=$random; b=$random; c=$random;
   pe=(k%2==0); ge=!pe;
  end
  drain();
 end
 // Independent numerical checks on full core, fixed config until drained.
 en=0; v=0; me=1; re=1; le=1; pe=0; ge=0; mi=2;
 reset_core(); golden=1; er=0; ew=2; expected[0]=120; expected[1]=0;
 // Q10: 100*1 + 50*1 - 10 + (-20) = 120. Bias captured at first tap, skip at last.
 tap(100,1024,-10,0); tap(50,1024,999,-20);
 tap(-100,1024,0,0); tap(-50,1024,999,0);
 drain(); if(er!=ew) $fatal(1,"golden count %0d/%0d",er,ew);
 golden=0;
 // MAC bypass + ReLU + MAX
 me=0; re=0; le=1; pe=1; ge=0; pi=4;
 reset_core(); golden=1; er=0; ew=1; expected[0]=9;
 tap(-7,0,0,0); tap(9,0,0,0); tap(2,0,0,0); tap(3,0,0,0);
 drain(); if(er!=ew) $fatal(1,"max golden count"); golden=0;
 // Signed floor average: (-7+2+3-1)/4 = -1
 me=0; re=0; le=0; pe=0; ge=1; gi=4;
 reset_core(); golden=1; er=0; ew=1; expected[0]=-1;
 tap(-7,0,0,0); tap(2,0,0,0); tap(3,0,0,0); tap(-1,0,0,0);
 drain(); if(er!=ew) $fatal(1,"gap golden count"); golden=0;
 $display("PASS tb_all: %0d cycle comparisons, %0d core outputs",checks,outputs); $finish;
end
initial begin #2000000; $fatal(1,"timeout"); end
endmodule
