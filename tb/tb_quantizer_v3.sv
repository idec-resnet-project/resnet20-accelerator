`timescale 1ns/1ps
module tb_quantizer_v3;
 reg signed [33:0] q;
 wire signed [15:0] a,b;
 quantizer_jk u(q,a); requantize_ref r(q,b);
 integer i,j,checks=0;
 reg signed [63:0] x, expected;
 task automatic check(input signed [63:0] v);
 begin
  q=v; #1; x=$signed(q);
  expected=(x<0)?-((-x+512)/1024):((x+512)/1024);
  if(expected>32767) expected=32767;
  if(expected< -32768) expected=-32768;
  if(a!==b || $signed(a)!==expected) $fatal(1,"quant mismatch q=%0d got=%0d ref=%0d expected=%0d",q,a,b,expected);
  checks=checks+1;
 end endtask
 initial begin
  for(i=-4;i<=4;i=i+1) for(j=0;j<1024;j=j+1) begin
   check(64'sd32767*1024+i*1024+j); check(-64'sd32768*1024+i*1024+j); check(i*1024+j);
  end
  check(-64'sd8589934592); check(64'sd8589934591);
  for(i=0;i<10000;i=i+1) check({$random,$random});
  $display("PASS tb_quantizer_v3: %0d comparisons",checks); $finish;
 end
endmodule
