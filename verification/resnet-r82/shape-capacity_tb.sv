`timescale 1ns/1ps
module contract_tb;
    // Clock and reset
    bit clk;
    bit nrst;

    // Controller inputs
    bit en;
    logic [31:0] cfg;
    bit fv, fl;
    bit kv, kl;
    bit bv, bl;
    bit ov;
    bit rr;

    // Test counters
    integer ok_n = 0;
    integer err_n = 0;

    controller d(.clk(clk),.nrst(nrst),.cfg(cfg),.cfg_enable(en),.dma_feature_valid(fv),.dma_feature_last(fl),.dma_kernel_valid(kv),.dma_kernel_last(kl),.dma_bias_valid(bv),.dma_bias_last(bl),.out_enable(ov),.dma_result_ready(rr));
    controller #(.BRAM_FEATRE_CAPACITY(11)) tiny(.clk(clk),.nrst(nrst),.cfg(cfg),.cfg_enable(en),.dma_feature_valid(fv),.dma_feature_last(fl),.dma_kernel_valid(kv),.dma_kernel_last(kl),.dma_bias_valid(bv),.dma_bias_last(bl),.out_enable(ov),.dma_result_ready(rr));
    controller #(.BRAM_KERNEL_CAPACITY(8)) tinyk(.clk(clk),.nrst(nrst),.cfg(cfg),.cfg_enable(en),.dma_feature_valid(fv),.dma_feature_last(fl),.dma_kernel_valid(kv),.dma_kernel_last(kl),.dma_bias_valid(bv),.dma_bias_last(bl),.out_enable(ov),.dma_result_ready(rr));

    always #5 clk=~clk;
    task step; @(posedge clk); #1; endtask
    task send(input logic [31:0] c);
        cfg=c; en=1;step;en=0;
        repeat(2) begin if(d.state_now!==8'h02 || {d.dma_feature_ready,d.dma_kernel_ready,d.dma_bias_ready}!==0)$fatal(1,"prep state/ready");step;end
        if(d.state_now!==8'h02)$fatal(1,"prep phase");step;
    endtask
    task reject(input logic [31:0] c); send(c);if({d.state_now,d.resp_state}!==12'h808 || {d.dma_feature_ready,d.dma_kernel_ready,d.dma_bias_ready}!==0)$fatal(1,"reject %h state=%h resp=%h",c,d.state_now,d.resp_state);step;err_n++;endtask
    // Real stream counts, synthetic core only: bypass RUN slot generation, then drive one mock result each cycle in DRAIN.
    task run_cmd(input integer n,input logic [31:0] c,input integer wi,ci,co,wo,taps,fw,kw,sw);
    integer j; bit iscopy,isinput,was_bank;logic [2:0] was_log;logic [6:0] was_ch;
    begin iscopy=c[7:0]==8'h80;isinput=c[7:0]==1;was_bank=d.fmem_active_bank;was_log=d.main_side_log;was_ch=d.main_channels;send(c);
    if(d.state_now!==(isinput?8'h04:iscopy?8'h10:8'h08))$fatal(1,"row=%0d state=%h",n,d.state_now);
    if(d.input_width!==wi || d.input_channel!==ci || d.output_channel!==co || d.output_width!==wo || d.mac_iteration!==taps || d.feature_words!==fw || d.stored_words!==sw || (!iscopy && d.kernel_words!==kw) || (!isinput && d.gap_iteration!==wo*wo))$fatal(1,"bounds row %d fw=%d kw=%d",n,d.feature_words,d.kernel_words);
    if(n==0 && {tiny.state_now,tiny.resp_state}!==12'h808)$fatal(1,"undersized FB accepted");
    if(n==1 && {tinyk.state_now,tinyk.resp_state}!==12'h808)$fatal(1,"undersized KB accepted");
    if(isinput)begin if(d.main_valid || d.rb_valid)$fatal(1,"INPUT failed to invalidate");fv=1;for(j=0;j<fw;j++)begin fl=(j==fw-1); if(!d.dma_feature_ready || d.fmem_wr_addr!==j || !d.fmem_wr_dma)$fatal(1,"feature handshake");step;end fv=0;fl=0;end
    else begin
        if(!iscopy) begin for(j=0;j<kw;j++)begin kv=1;kl=(j==kw-1);bv=j<co;bl=(j==co-1);#0.001; if(!d.dma_kernel_ready || d.kmem_wr_addr!==j || (j<co && !d.dma_bias_ready) || (j>=co && d.dma_bias_ready))$fatal(1,"param handshake");step;end kv=0;bv=0;kl=0;bl=0;step;end
        if(d.state_now!==8'h10)$fatal(1,"no RUN"); force d.run_end=1'b1;step;release d.run_end;
        if(d.state_now!==8'h20)$fatal(1,"no DRAIN");ov=1;for(j=0;j<sw;j++) begin #0.001;if((c[7] && (d.fmem_wr_en || !d.rmem_wr_en)) || (!c[7] && (d.rmem_wr_en || !d.fmem_wr_en)))$fatal(1,"destination");step;end ov=0;step;
        if(c[7])begin if(d.fmem_active_bank!==was_bank || d.main_side_log!==was_log || d.main_channels!==was_ch || !d.rb_valid || (1<<d.rb_side_log)!==wo || d.rb_channels!==co)$fatal(1,"RB/main row %0d",n);end
        else if(!c[1] && (d.fmem_active_bank===was_bank || (1<<d.main_side_log)!==(c[2]?1:wo) || d.main_channels!==co || (c[5] && d.rb_valid)))$fatal(1,"publish row %0d",n);
        if(c[1]) begin if(d.state_now!==8'h40)$fatal(1,"no OUTPUT");for(j=0;j<co;j++)begin rr=0;step;if(!d.dma_result_valid || d.dma_result_last!==(j==co-1) || d.fmem_rd_addr!==j)$fatal(1,"output handshake");step;rr=1;step;end rr=0;if(d.main_valid || d.rb_valid || !d.end_of_file)$fatal(1,"FC end");end
    end
    if({d.state_now,d.resp_state}!==12'h011)$fatal(1,"not done %d %h %h",n,d.state_now,d.resp_state);ok_n++;end endtask
    initial begin step;step;nrst=1;step;reject(32'h03c20a50);reject(32'h00871c01);reject(32'h009f7d01);reject(32'h009f7c00);reject(32'h009f7X01);
    // Interrupt INPUT with early TLAST: previous frame cannot be used.
    send(32'h009f7c01);fv=1;fl=1;step;fv=0;fl=0;if({d.state_now,d.resp_state}!==12'h80a || d.main_valid)$fatal(1,"partial INPUT");step;reject(32'h03c20a50);
    run_cmd(0,32'h009f7c01,32, 3, 0, 32, 0, 3072, 0, 0);
    reject(32'h03df7c80);
    reject(32'h03c20850);
    reject(32'h03c20b50);
    reject(32'h03c20e50);
    reject(32'h03c20a58);
    reject(32'h03c20a40);
    reject(32'h03820a50);
    run_cmd(1,32'h03c20a50,32, 3, 16, 32, 27, 3072, 432, 16384);
    reject(32'h03c20a70);
    reject(32'h03df7880);
    reject(32'h07c000c0);
    run_cmd(2,32'h03df7c80,32, 16, 16, 32, 1, 16384, 256, 16384);
    run_cmd(3,32'h03c20a50,32, 16, 16, 32, 144, 16384, 2304, 16384);
    run_cmd(4,32'h03c20a70,32, 16, 16, 32, 144, 16384, 2304, 16384);
    reject(32'h03c20a70);
    run_cmd(5,32'h03df7c80,32, 16, 16, 32, 1, 16384, 256, 16384);
    run_cmd(6,32'h03c20a50,32, 16, 16, 32, 144, 16384, 2304, 16384);
    run_cmd(7,32'h03c20a70,32, 16, 16, 32, 144, 16384, 2304, 16384);
    run_cmd(8,32'h03df7c80,32, 16, 16, 32, 1, 16384, 256, 16384);
    run_cmd(9,32'h03c20a50,32, 16, 16, 32, 144, 16384, 2304, 16384);
    run_cmd(10,32'h03c20a70,32, 16, 16, 32, 144, 16384, 2304, 16384);
    run_cmd(11,32'h07c001c0,32, 16, 32, 16, 16, 16384, 512, 8192);
    reject(32'h03c20a70);
    run_cmd(12,32'h07c20b50,32, 16, 32, 16, 144, 16384, 4608, 8192);
    run_cmd(13,32'h07c20a70,16, 32, 32, 16, 288, 8192, 9216, 8192);
    run_cmd(14,32'h07cf3c80,16, 32, 32, 16, 1, 8192, 1024, 8192);
    run_cmd(15,32'h07c20a50,16, 32, 32, 16, 288, 8192, 9216, 8192);
    run_cmd(16,32'h07c20a70,16, 32, 32, 16, 288, 8192, 9216, 8192);
    run_cmd(17,32'h07cf3c80,16, 32, 32, 16, 1, 8192, 1024, 8192);
    run_cmd(18,32'h07c20a50,16, 32, 32, 16, 288, 8192, 9216, 8192);
    run_cmd(19,32'h07c20a70,16, 32, 32, 16, 288, 8192, 9216, 8192);
    run_cmd(20,32'h0fc001c0,16, 32, 64, 8, 32, 8192, 2048, 4096);
    run_cmd(21,32'h0fc20b50,16, 32, 64, 8, 288, 8192, 18432, 4096);
    run_cmd(22,32'h0fc20a70,8, 64, 64, 8, 576, 4096, 36864, 4096);
    run_cmd(23,32'h0fc71c80,8, 64, 64, 8, 1, 4096, 4096, 4096);
    run_cmd(24,32'h0fc20a50,8, 64, 64, 8, 576, 4096, 36864, 4096);
    run_cmd(25,32'h0fc20a70,8, 64, 64, 8, 576, 4096, 36864, 4096);
    run_cmd(26,32'h0fc71c80,8, 64, 64, 8, 1, 4096, 4096, 4096);
    run_cmd(27,32'h0fc20a50,8, 64, 64, 8, 576, 4096, 36864, 4096);
    reject(32'h02400042);
    run_cmd(28,32'h0fc20a74,8, 64, 64, 8, 576, 4096, 36864, 64);
    reject(32'h0fc20a74);
    run_cmd(29,32'h02400042,1, 64, 10, 1, 64, 64, 640, 10);
    reject(32'h02400042);$display("PASS R82_SHAPE_CONTRACT canonical=%0d rejected=%0d partial_input=1 capacity=2",ok_n,err_n);$finish;end endmodule