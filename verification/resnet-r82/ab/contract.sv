`timescale 1ns/1ps
module contract;
    typedef enum int {FEATURE,KERNEL,BIAS,RESULT} model_stream_e;
    `include "model_program.svh"
    // Clock and reset
    bit clk = 0;
    bit nrst;

    // AXI-Lite register stimulus and responses
    bit av, wv;
    bit [31:0] wd;
    wire ar, wr, bv;
    wire [1:0] br;

    // Register-to-controller command and response
    wire cwe;
    wire [31:0] cmd;
    wire [3:0] resp;

    // Controller stream stimulus
    bit fv, fl;
    bit kv, kl;
    bit biv, bl;
    bit rr, oe;

    // Controller stream handshakes
    wire fr, kr, bir;
    wire rv, rl;

    // Scenario state and trace history
    int row, serial, cycles;
    string scenario;
    bit oracle;
    logic [63:0] history[8];
    int hist;

    // Per-row expected stream counts
    int code[30], fw[30], kw[30], bw[30], ow[30];
    int tf, tk, tb, to_;
    bit baseline;

    axi_lite_reg regfile(.s_axi_aclk(clk),.s_axi_aresetn(nrst),.s_axi_awaddr(32'h60000000),.s_axi_awprot(3'b0),.s_axi_awvalid(av),.s_axi_awready(ar),.s_axi_wdata(wd),.s_axi_wstrb(4'hf),.s_axi_wvalid(wv),.s_axi_wready(wr),.s_axi_bready(1'b1),.s_axi_bvalid(bv),.s_axi_bresp(br),.s_axi_araddr(32'b0),.s_axi_arprot(3'b0),.s_axi_arvalid(1'b0),.s_axi_rready(1'b0),.cfg_data(cmd),.cfg_write(cwe),.cfg_status(resp));
    controller dut(.clk(clk),.nrst(nrst),.cfg(cmd),.cfg_enable(cwe),.cfg_response_out(resp),.out_enable(oe),.dma_feature_valid(fv),.dma_feature_ready(fr),.dma_feature_last(fl),.dma_kernel_valid(kv),.dma_kernel_ready(kr),.dma_kernel_last(kl),.dma_bias_valid(biv),.dma_bias_ready(bir),.dma_bias_last(bl),.dma_result_valid(rv),.dma_result_ready(rr),.dma_result_last(rl));

    always #5 clk=~clk;
    always @(posedge clk) begin history[hist%8]={cmd[27:0],dut.state_now,resp,fr,fv,fl,kr,kv,kl,bir,biv,bl,rv,rr,rl,oe,3'b0}; hist++; cycles++; end
    task fail(input string msg); for(int i=0;i<8;i++) $display("TRACE preedge=%0d packed=%h",cycles-8+i,history[(hist+i)%8]);$display("FAIL scenario=%s row=%0d cmd=%08h state=%h response=%h cycle=%0d %s",scenario,row,cmd,dut.state_now,resp,cycles,msg);$fatal(1,"contract");endtask
    `define EQ(x,y) if ((x) !== (y)) fail($sformatf("%s=%0d expected=%0d",`"x`",(x),(y)));
    task tick; @(negedge clk); endtask
    task rst; nrst=0;av=0;wv=0;fv=0;kv=0;biv=0;rr=0;oe=0;fl=0;kl=0;bl=0;repeat(3) tick();nrst=1;tick();`EQ(resp,0) endtask
    task command(input bit[31:0] v); int t;
        av=1;wd=v;#1;`EQ(ar,1) tick();av=0;wv=1;#1;`EQ(wr,1) tick();wv=0;`EQ(bv,1) `EQ(br,0) `EQ(cwe,1) tick();
        t=0;while(resp===0 && t<24)begin tick();t++;end if(!resp)fail("decode timeout");endtask
    task feature(input int n,input bit miss=0);`EQ(fr,1) fv=0;fl=1;tick();`EQ(fr,1)
        for(int i=0;i<n;i++)begin if(i%509==7)begin fv=0;tick();end fv=1;fl=(i==n-1)&&!miss;#1;`EQ(fr,1) `EQ(dut.fmem_wr_en,1) `EQ(dut.fmem_wr_bank,0) `EQ(dut.fmem_wr_addr,i) tick();end fv=0;fl=0;if(baseline) tf+=n;endtask
    // Serial kernel then bias matches the board's single routed stream, with gaps/TLAST ignored while VALID=0.
    task params(input int nk,nb);`EQ(kr,1) `EQ(bir,1) kl=1;bl=1;tick();for(int i=0;i<nk;i++)begin if(i%991==9)begin kv=0;tick();end kv=1;kl=(i==nk-1);#1;`EQ(kr,1) `EQ(dut.kmem_wr_en,1) `EQ(dut.kmem_wr_addr,i) tick();end kv=0;kl=0;`EQ(kr,0) `EQ(bir,1)
        for(int i=0;i<nb;i++)begin biv=1;bl=(i==nb-1);#1;`EQ(bir,1) `EQ(dut.bmem_wr_en,1) `EQ(dut.bmem_wr_addr,i) tick();end biv=0;bl=0;`EQ(bir,0) tick();`EQ(dut.in_run_state,1) if(baseline)begin tk+=nk;tb+=nb;end endtask
    // Check true S3 read addresses and padding for the RGB stem's first window (27 unforced issues).
    task rgb; int y,x,c,t,adr; t=0;while(!dut.slot_valid_s3 && t<12)begin tick();t++;end `EQ(dut.slot_valid_s3,1)
        for(int j=0;j<27;j++)begin c=j/9;y=(j%9)/3-1;x=j%3-1;adr=(x<0||y<0)?0:(y*32+x)*3+c;`EQ(dut.slot_valid_s3,1) `EQ(dut.fmem_rd_addr,adr) `EQ(dut.feature_out_of_bounds_s3,(x<0||y<0)) `EQ(dut.kmem_rd_addr,j) tick();end endtask
    // shortcut: RUN end is forced once except FC; model core output-valid only (no MAC, BRAM or TDATA).
    // All transfer counts and each core-result write address are actually handshaken; never force shape/counters/DONE.
    task execute(input int idx); instruction_t q;int op,iw,ih,ic,oc,k,x,y,macs,n,pixels,ad,expected_bank;bit id,skip;
        row=idx;q=PROGRAM[idx];op=q.op;iw=q.width;ih=q.height;ic=q.cin;id=(op==128);skip=(op&128)!=0;oc=id?ic:q.cout;k=id?1:q.kernel_size;
        command(code[idx]);if(op==1)begin `EQ(resp,2) `EQ(dut.input_width,iw) `EQ(dut.input_height,ih) `EQ(dut.input_channel,ic) feature(fw[idx]);`EQ(resp,1) end
        else begin `EQ(resp,(id?4:2)) `EQ(dut.input_width,iw) `EQ(dut.input_height,ih) `EQ(dut.input_channel,ic) `EQ(dut.output_channel,oc) `EQ(dut.size_kernel,k)
        x=(iw+2*q.padding-k)/q.stride+1;y=(ih+2*q.padding-k)/q.stride+1;macs=id?1:k*k*ic;pixels=x*y;n=(op&4)?oc:pixels*oc;
        `EQ(dut.output_width,x) `EQ(dut.output_height,y) `EQ(dut.mac_iteration,macs) `EQ(dut.gap_iteration,pixels) `EQ(dut.expected_result_words,n) `EQ(dut.mac_enable,(op&64)!=0) `EQ(dut.residual_enable,(op&32)!=0) `EQ(dut.relu_enable,(op&16)!=0) `EQ(dut.gap_enable,(op&4)!=0)
        expected_bank=dut.fmem_rd_bank;if(!id)params(kw[idx],bw[idx]);else begin `EQ(kr,0) `EQ(bir,0) end if(idx==1)rgb();
        if(op!=66) begin force dut.run_end=1;tick();release dut.run_end;end else begin for(int i=0;i<macs*oc;i++)begin `EQ(dut.in_run_state,1) tick();end end `EQ(dut.in_drain_state,1)
        for(int i=0;i<n;i++)begin oe=1;#1;ad=(op&4)?i:(i%pixels)*oc+i/pixels;if(skip)begin `EQ(dut.rmem_wr_en,1) `EQ(dut.fmem_wr_en,0) `EQ(dut.rmem_wr_addr,ad) end else begin `EQ(dut.rmem_wr_en,0) `EQ(dut.fmem_wr_en,1) `EQ(dut.fmem_wr_addr,ad) `EQ(dut.fmem_wr_bank,!expected_bank) end tick();end oe=0;tick();
        if(ow[idx])begin `EQ(resp,6) for(int i=0;i<ow[idx];i++)begin rr=0;tick();`EQ(rv,1) `EQ(rl,i==ow[idx]-1) `EQ(dut.fmem_rd_addr,i) tick();`EQ(rv,1) `EQ(rl,i==ow[idx]-1) `EQ(dut.fmem_rd_addr,i) rr=1;tick();end rr=0;`EQ(dut.end_of_file,1) if(baseline)to_+=ow[idx];end
        `EQ(resp,1) if(op!=66)begin `EQ(dut.fmem_rd_bank,(skip?expected_bank:!expected_bank)) end end
        if(baseline) $display("ROW %02d %07h in=%0dx%0dx%0d out=%0dx%0dx%0d k=%0d iter=%0d f/k/b/r=%0d/%0d/%0d/%0d",idx,code[idx],iw,ih,ic,(op==1?iw:x),(op==1?ih:y),(op==1?ic:oc),k,(op==1?0:macs),fw[idx],kw[idx],bw[idx],ow[idx]);endtask
    task fail_projection; command(code[11]);`EQ(resp,2) kv=1;kl=0;tick();kl=1;tick();kv=0;kl=0;`EQ(resp,10) `EQ(dut.rmem_wr_en,0) tick();endtask
    task bad(input string name,input int c);scenario=name;command(c);`EQ(resp,8) `EQ(fr,0) `EQ(kr,0) `EQ(bir,0) `EQ(dut.in_run_state,0) $display("NEG %s response=8",name);tick();endtask
    initial begin int fd,j;oracle=$test$plusargs("ORACLE");scenario="firmware";fd=$fopen("replay.dat","r");if(!fd)fail("replay missing");for(int i=0;i<30;i++)begin if($fscanf(fd,"%d %h %d %d %d %d",j,code[i],fw[i],kw[i],bw[i],ow[i])!=6)fail("bad replay");`EQ(j,i) `EQ(code[i],pack_instruction(PROGRAM[i])) `EQ(fw[i],stream_words(PROGRAM[i],FEATURE)) `EQ(kw[i],stream_words(PROGRAM[i],KERNEL)) `EQ(bw[i],stream_words(PROGRAM[i],BIAS)) `EQ(ow[i],stream_words(PROGRAM[i],RESULT)) end $fclose(fd);
        rst();baseline=1;for(int i=0;i<30;i++)begin if(i==29)begin bad("FC wrong Cout=9 after legal GAP",code[29]-(1<<22));bad("FC stride2 after legal GAP",code[29]+(1<<8));scenario="firmware";end execute(i);end baseline=0;`EQ(tf,3072) `EQ(tk,270896) `EQ(tb,794) `EQ(to_,10) $display("TOTAL f/k/b/r=%0d/%0d/%0d/%0d",tf,tk,tb,to_);
        bad("completed FC cleared image",code[29]);scenario="second input after FC";execute(0);execute(1);scenario="off-table conv before skip";if(oracle)begin bad("R8.1 rejects off-table repeated conv",code[3]);end else begin execute(3);$display("ALT extra conv accepted AND completed before first skip, 32x32x16 preserved");end
        rst();bad("no INPUT",code[1]);bad("bad INPUT width 31",code[0]-(1<<10));scenario="feature early TLAST";command(code[0]);fv=1;fl=1;tick();fv=0;fl=0;`EQ(resp,10) $display("NEG feature early TLAST=A");tick();
        scenario="feature missing TLAST";command(code[0]);feature(fw[0],1);`EQ(resp,10) $display("NEG feature missing TLAST=A");tick();
        scenario="kernel early TLAST";execute(0);command(code[1]);kv=1;kl=1;tick();kv=0;kl=0;`EQ(resp,10) $display("NEG kernel early TLAST=A");rst();
        scenario="bias missing TLAST";execute(0);command(code[1]);biv=1;bl=0;repeat(16)tick();biv=0;`EQ(resp,10) $display("NEG bias missing TLAST=A");rst();execute(0);execute(1);
        bad("residual without skip",code[4]);bad("FC before GAP",code[29]);bad("identity skip wrong shape",code[2]-(1<<10));bad("projection malformed non-square",code[11]+(1<<10));
        if(!oracle)begin scenario="projection mismatch";execute(11);bad("projection residual incompatible with pending 16x16x32 skip",code[4]);end
        scenario="restart after work";execute(0);execute(1);execute(2);execute(0);execute(1);if(!oracle)begin bad("restart invalidated same-shape skip",code[4]);execute(2);execute(4);bad("residual consumed same-shape skip",code[4]);end execute(0);
        if(!oracle)begin scenario="failed projection keeps previous RB";execute(1);execute(2);fail_projection();execute(4);$display("CHECK failed projection before RUN preserved prior identity RB; residual completed");scenario="failed projection cannot publish an RB";fail_projection();execute(12);bad("failed projection cannot authorize matching-shape residual",code[13]);scenario="failed INPUT kills prior main";command(code[0]);fv=1;fl=1;tick();fv=0;fl=0;`EQ(resp,10) tick();bad("failed INPUT invalidated prior main",code[15]);execute(0);end
        scenario="reset in parameter packet";command(code[1]);kv=1;tick();rst();bad("reset invalidated input",code[1]);execute(0);execute(1);
        $display("PASS contract oracle=%0d cycles=%0d",oracle,cycles);$finish;end
    initial begin #50000000;fail("watchdog");end
endmodule


