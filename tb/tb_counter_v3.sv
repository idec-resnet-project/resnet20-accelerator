`timescale 1ns/1ps
module tb_counter_v3;
 reg clk=0, rst_n=0, en=0, valid=0;
 always #5 clk=~clk;
 reg [15:0] iter=0, value=0;
 wire [15:0] dec;
 wire f,l,z,fr,lr,zr;
 reg signed [15:0] data=0;
 wire pv,pr; wire signed [15:0] pd,prd;
 decrement_prefix_jk #(.W(16)) d(value,dec);
 window_counter_jk w(clk,rst_n,en,valid,iter,f,l,z);
 window_counter_ref r(clk,rst_n,en,valid,iter,fr,lr,zr);
 maxpool_jk #(.ITER_CNT(16)) p(clk,rst_n,en,valid,iter,data,pv,pd);
 pooling_ref #(.ITER_CNT(16)) q(clk,rst_n,en,valid,iter,data,pr,prd);
 integer i,j,k,checks=0;
 reg [15:0] sizes [0:10];
 always @(posedge clk) if(rst_n) begin
   if ({f,l,z} !== {fr,lr,zr}) $fatal(1,"counter mismatch t=%0t",$time);
   #1;
   if ({pv,pd} !== {pr,prd}) $fatal(1,"maxpool mismatch t=%0t",$time);
   checks=checks+1;
 end
 initial begin
   for(i=0;i<65536;i=i+1) begin
     value=i; #1;
     if(dec !== (value-16'd1)) $fatal(1,"decrement mismatch %0d",i);
   end
   sizes[0]=0; sizes[1]=1; sizes[2]=2; sizes[3]=15; sizes[4]=16;
   sizes[5]=17; sizes[6]=255; sizes[7]=256; sizes[8]=257; sizes[9]=32768; sizes[10]=65535;
   @(negedge clk); rst_n=1;
   for(j=0;j<11;j=j+1) begin
     @(negedge clk); rst_n=0; en=0; valid=0;
     @(negedge clk); rst_n=1;
     for(k=0;k<2;k=k+1) begin
       for(i=0;i<(sizes[j]==0?1:sizes[j]);i=i+1) begin
         @(negedge clk); en=1; valid=1; iter=(i==0)?sizes[j]:$random; data=$random;
       end
     end
     @(negedge clk); valid=0;
     repeat(3) @(negedge clk);
   end
   for(i=0;i<10000;i=i+1) begin
     @(negedge clk); en=$urandom_range(0,1); valid=$urandom_range(0,1); iter=$urandom_range(0,65535); data=$random;
   end
   @(negedge clk); $display("PASS tb_counter_v3: 65536 decrements, %0d cycle comparisons",checks); $finish;
 end
endmodule
