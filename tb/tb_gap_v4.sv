`timescale 1ns/1ps
module tb_gap_v4;
reg clk=0,rst_n=0,en=0,v=0;
always #5 clk=~clk;
reg [15:0] iter=1;
reg signed [15:0] a=0;
wire [1:0] jv,rv;
wire signed [15:0] jd[0:1],rd[0:1];
genvar g;
generate for(g=0;g<2;g=g+1) begin: check_round
 avgpool_jk #(.ITER_CNT(16),.GAP_ROUND(g)) j(clk,rst_n,en,v,iter,a,jv[g],jd[g]);
 avgpool_v3c_check #(.ITER_CNT(16),.GAP_ROUND(g)) r(clk,rst_n,en,v,iter,a,rv[g],rd[g]);
end endgenerate
integer i,k,checks=0;
always @(posedge clk) begin #1; if(rst_n) begin
 if ({jv,jd[0],jd[1]} !== {rv,rd[0],rd[1]}) $fatal(1,"GAP mismatch t=%0t",$time);
 checks=checks+1;
end end
initial begin
 repeat(3) @(negedge clk); rst_n=1;
 for(k=0;k<16;k=k+1) begin
  @(negedge clk); rst_n=0; en=0; v=0;
  @(negedge clk); rst_n=1;
  for(i=0;i<2*(1<<k);i=i+1) begin
   @(negedge clk); en=1; v=1; iter=(i%(1<<k)==0)?(1<<k):$random; a=$random;
  end
  @(negedge clk); v=0; repeat(4) @(negedge clk);
 end
 for(i=0;i<20000;i=i+1) begin
  @(negedge clk); en=$urandom_range(0,1); v=$urandom_range(0,1); iter=$urandom_range(0,65535); a=$random;
 end
 @(negedge clk); $display("PASS tb_gap_v4: %0d comparisons, round 0/1",checks); $finish;
end
initial begin #3000000; $fatal(1,"timeout"); end
endmodule
