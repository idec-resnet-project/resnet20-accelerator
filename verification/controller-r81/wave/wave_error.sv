`timescale 1ns/1ps
module wave_error;
    // Clock and reset
    bit clk = 0;
    bit nrst = 0;

    // Controller inputs
    bit en = 0;
    logic [31:0] cmd = 0;
    bit fv = 0;
    bit fl = 0;
    bit kv = 0;
    bit kl = 0;
    bit bv = 0;
    bit bl = 0;

    // Probe sample counter
    int n = 0;

    controller d(.clk(clk),.nrst(nrst),.cfg(cmd),.cfg_enable(en),.out_enable(1'b0),
        .dma_feature_valid(fv),.dma_feature_last(fl),.dma_kernel_valid(kv),.dma_kernel_last(kl),
        .dma_bias_valid(bv),.dma_bias_last(bl),.dma_result_ready(1'b0));

    always #1 clk=~clk;
    task sample(input string tag,input logic [11:0] expected);
        logic [11:0] pre_sr; logic [31:0] pre_cfg; logic [1:0] pre_en; bit hk; logic [1:0] dones,accept_last;
        @(posedge clk); n++; pre_sr={d.state_now,d.resp_state};pre_cfg=d.cfg_update;pre_en={en,d.cfg_transition};hk=d.dma_feature_hk;dones={d.kernel_done,d.bias_done};accept_last={d.dma_kernel_hk && kl,d.dma_bias_hk && bl};#1ps;
        $display("NEG %0d %s state/resp=%03h>%02h%01h enable/transition=%b>%b%b cfg=%08h>%08h feat_hk=%b last=%b KB/BB.last_hk=%b done=%b>%b%b",n,tag,pre_sr,d.state_now,d.resp_state,pre_en,en,d.cfg_transition,pre_cfg,d.cfg_update,hk,fl,accept_last,dones,d.kernel_done,d.bias_done);
        if({d.state_now,d.resp_state} !== expected) $fatal(1,"unexpected %s",tag);
    endtask
    initial begin
        sample("reset",12'h010); @(negedge clk);nrst=1;cmd=32'hdeadbeef;en=1;
        sample("bad-capture",12'h020);@(negedge clk);en=0;sample("bad-decode",12'h808);sample("recover",12'h010);
        @(negedge clk);cmd=32'h00871c01;en=1;sample("input-capture",12'h020);@(negedge clk);en=0;sample("input-decode",12'h042);
        @(negedge clk);fv=1;fl=1;sample("early-tlast",12'h80a);@(negedge clk);fv=0;fl=0;sample("recover",12'h010);
        // A legal fresh INPUT advances the real row table to SKIP_CONV (12 kernel + 4 bias words).
        @(negedge clk);cmd=32'h00871c01;en=1;sample("restart",12'h020);@(negedge clk);en=0;sample("decode",12'h042);
        @(negedge clk);fv=1;repeat(191) @(posedge clk);n+=191;@(negedge clk);fl=1;sample("input-last",12'h011);
        @(negedge clk);fv=0;fl=0;en=1;cmd=32'h00c001c0;sample("param-capture",12'h020);@(negedge clk);en=0;sample("param-decode",12'h082);
        @(negedge clk);kv=1;repeat(11) @(posedge clk);n+=11;@(negedge clk);kl=1;sample("K0",12'h082);
        if({d.kernel_done,d.bias_done}!==2'b10) $fatal(1,"KB first");
        @(negedge clk);kv=0;kl=0;bv=1;repeat(3) @(posedge clk);n+=3;@(negedge clk);bl=1;sample("B0",12'h082);
        if({d.kernel_done,d.bias_done}!==2'b11) $fatal(1,"BB second");
        @(negedge clk);bv=0;bl=0;sample("B1",12'h104);sample("B2",12'h100);
        $display("ERROR_PROBE_PASS");$finish;
    end
endmodule

