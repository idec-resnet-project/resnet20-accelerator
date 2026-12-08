`timescale 1ns / 1ps
module tb_jk;
    reg clk=0, rst_n=0, enable=0, valid_in=0;
    reg signed [15:0] data_in=0, data_skip=0;
    wire rv, rr, sv, sr;
    wire signed [15:0] rd, rrd, sd, srd;
    relu_jk u_relu(clk,rst_n,enable,valid_in,data_in,rv,rd);
    relu_ref u_relu_ref(clk,rst_n,enable,valid_in,data_in,rr,rrd);
    residual_jk u_res(clk,rst_n,enable,valid_in,data_in,data_skip,sv,sd);
    residual_ref u_res_ref(clk,rst_n,enable,valid_in,data_in,data_skip,sr,srd);
    always #5 clk=~clk;
    reg pending=0;
    integer expected_relu=0, expected_res=0;
    integer next_relu=0, next_res=0, sum=0, checks=0;
    reg expected_valid=0;
    // Independent arithmetic scoreboard and cycle-by-cycle reference comparison.
    always @(posedge clk) begin
        if (!rst_n) begin
            pending=0; expected_valid=0; expected_relu=0; expected_res=0;
            next_relu=0; next_res=0;
        end else begin
            expected_valid=pending;
            if(pending) begin
                expected_relu=next_relu; expected_res=next_res;
            end else if(!enable) begin
                expected_relu=$signed(data_in); expected_res=$signed(data_in);
            end
            pending=enable && valid_in;
            next_relu=($signed(data_in)<0)?0:$signed(data_in);
            sum=$signed(data_in); sum=sum+$signed(data_skip);
            next_res=(sum>32767)?32767:((sum< -32768)? -32768:sum);
        end
        #1;
        if(rv !== expected_valid || sv !== expected_valid ||
           $signed(rd) !== expected_relu || $signed(sd) !== expected_res ||
           {rv,rd,sv,sd} !== {rr,rrd,sr,srd})
            $fatal(1,"Mismatch t=%0t en=%b valid=%b relu=%0d exp=%0d res=%0d exp=%0d",$time,enable,valid_in,rd,expected_relu,sd,expected_res);
        checks=checks+1;
    end
    task automatic drive(input bit e, input bit v, input integer a, input integer b);
        @(negedge clk); enable=e; valid_in=v; data_in=a; data_skip=b;
    endtask
    integer i;
    initial begin
        repeat(2) @(negedge clk); rst_n=1;
        drive(1,1,-10,3); drive(1,1,0,0); drive(1,1,15,20);
        drive(1,1,32767,1); drive(1,1,-32768,-1);
        drive(1,1,32767,32767); drive(1,1,-32768,-32768);
        drive(1,1,32767,-32768); drive(1,1,-32768,32767);
        drive(1,0,123,456); drive(0,1,-123,456);
        drive(1,1,100,200); drive(0,0,-55,0); drive(0,1,66,0);
        for(i=0;i<10000;i=i+1) drive($urandom_range(0,1),$urandom_range(0,1),$random,$random);
        @(negedge clk); rst_n=0;
        repeat(2) @(negedge clk); rst_n=1;
        drive(1,1,-32768,32767); drive(0,0,0,0); drive(0,0,0,0);
        @(negedge clk); $display("PASS: %0d cycle checks",checks); $finish;
    end
endmodule
