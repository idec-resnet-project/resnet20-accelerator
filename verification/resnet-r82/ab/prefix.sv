`timescale 1ns/1ps
module prefix;
    // Clock and reset
    bit clk = 0;
    bit rst;

    // AXI-Lite stimulus and responses
    bit av, wv, arv;
    bit [31:0] wd;
    wire awr, wr, bv, arr, rv;
    wire [31:0] rd;
    wire [1:0] br, rp;

    // AXI-Stream stimulus and ready
    bit fv, fl;
    bit [15:0] fd;
    bit kv, kl;
    bit [15:0] kd;
    bit bv_, bl;
    bit [15:0] bd;
    wire fr, kr, brr;

    // Fixture files and test state
    int fhex, wbin, transcript, stage, seen, nonzero;
    bit oracle;
    reg [15:0] image[0:3071];
    string fixture;

    // Passive result monitor state
    reg [15:0] saved[0:16383];
    int skips, consumed, results;

    axi_bottleneck dut(.s_axi_aclk(clk),.s_axi_aresetn(rst),.s_axi_awaddr(32'h60000000),.s_axi_awprot(3'b0),.s_axi_awvalid(av),.s_axi_awready(awr),.s_axi_wdata(wd),.s_axi_wstrb(4'hf),.s_axi_wvalid(wv),.s_axi_wready(wr),.s_axi_bvalid(bv),.s_axi_bresp(br),.s_axi_bready(1'b1),.s_axi_araddr(32'h60000000),.s_axi_arprot(3'b0),.s_axi_arvalid(arv),.s_axi_arready(arr),.s_axi_rvalid(rv),.s_axi_rready(1'b1),.s_axi_rdata(rd),.s_axi_rresp(rp),.s_axis_feature_tvalid(fv),.s_axis_feature_tdata(fd),.s_axis_feature_tready(fr),.s_axis_feature_tlast(fl),.s_axis_kernel_tvalid(kv),.s_axis_kernel_tdata(kd),.s_axis_kernel_tready(kr),.s_axis_kernel_tlast(kl),.s_axis_bias_tvalid(bv_),.s_axis_bias_tdata(bd),.s_axis_bias_tready(brr),.s_axis_bias_tlast(bl),.m_axis_output_tready(1'b1));

    always #5 clk=~clk;
    `define CHECK(x) if((x)!==1'b1) $fatal(1,"PREFIX fail time=%t cmd=%h status=%h check=%s",$time,wd,dut.cfg_response,`"x`");
    task tick;@(negedge clk);endtask
    task writecmd(input int v);av=1;wd=v;#1;`CHECK(awr) tick();av=0;wv=1;#1;`CHECK(wr) tick();wv=0;`CHECK(bv && br==0) tick();endtask
    task completed;wait(dut.cfg_response==1 || dut.cfg_response[3]);tick();arv=1;#1;`CHECK(arr) tick();arv=0;`CHECK(rv && rp==0 && rd=={4'h1,wd[27:0]}) tick();endtask
    function automatic int next16();int lo,hi;lo=$fgetc(wbin);hi=$fgetc(wbin);if(lo<0||hi<0)$fatal(1,"short weights");return (hi<<8)|lo;endfunction
    task loadparams(input int nk);wait(kr || dut.cfg_response[3]);tick();for(int i=0;i<nk;i++)begin kv=1;kd=next16();kl=(i==nk-1);#1;`CHECK(kr) tick();end kv=0;kl=0;for(int i=0;i<16;i++)begin bv_=1;bd=next16();bl=(i==15);#1;`CHECK(brr) tick();end bv_=0;bl=0;endtask
    // Passive result monitor only. These are the bank/address/data actually written by the real MAC/BRAM path.
    `define TOP dut.u_top_bottleneck
    always @(posedge clk) if((stage==1 ||stage==3) && `TOP.fmem_wr_en && !`TOP.fmem_wr_dma)begin
        `CHECK(stage==1||stage==3) `CHECK(!$isunknown({`TOP.fmem_wr_bank,`TOP.fmem_wr_addr,`TOP.fmem_wr_data}))
        `CHECK(`TOP.fmem_wr_bank==(stage==1)) `CHECK(`TOP.fmem_wr_addr==((seen%1024)*16+seen/1024))
        if(stage==3)saved[`TOP.fmem_wr_addr]=`TOP.fmem_wr_data; $fdisplay(transcript,"%0d %0d %04h %04h",stage,`TOP.fmem_wr_bank,`TOP.fmem_wr_addr,`TOP.fmem_wr_data);seen++;if(`TOP.fmem_wr_data!=0)nonzero++;end
    always @(posedge clk) begin
        if(stage==5 && `TOP.rmem_wr_en)begin `CHECK(`TOP.rmem_wr_addr==(skips%1024)*16+skips/1024) `CHECK(`TOP.core_out_data===saved[`TOP.rmem_wr_addr]) skips++;end
        if(stage==6)begin `CHECK(!`TOP.rmem_wr_en && !`TOP.fmem_wr_en) end
        if(stage==7 && `TOP.in_enable && `TOP.feed_skip)begin `CHECK(`TOP.core_in_data===saved[(consumed%1024)*16+consumed/1024]) consumed++;end
        if(stage==7 && `TOP.fmem_wr_en)results++;
    end
    initial begin oracle=$test$plusargs("ORACLE");fhex=$fopen("fixture.path","r");if(!fhex || $fscanf(fhex,"%s",fixture)!=1)$fatal(1,"fixture missing");$fclose(fhex);$readmemh({fixture,"/input_q5_10.hex"},image);wbin=$fopen({fixture,"/weight.bin"},"rb");transcript=$fopen("feature-writes.txt","w");`CHECK(wbin!=0 && transcript!=0) repeat(5)tick();rst=1;repeat(5)tick();writecmd('h09f7c01);wait(fr);tick();for(int i=0;i<3072;i++)begin fv=1;fd=image[i];fl=(i==3071);#1;`CHECK(fr) tick();end fv=0;fl=0;completed();
        stage=1;writecmd('h3c20a50);loadparams(432);completed();`CHECK(seen==16384 && nonzero>0) $display("PREFIX stem writes=%0d nonzero=%0d",seen,nonzero);
        if(oracle)begin stage=2;writecmd('h3df7c80);completed();end
        seen=0;nonzero=0;stage=3;writecmd('h3c20a50);loadparams(2304);completed();`CHECK(seen==16384 && nonzero>0) $display("PREFIX conv1 writes=%0d nonzero=%0d oracle_skip_inserted=%0d",seen,nonzero,oracle);$fclose(transcript);
        if(!oracle)begin stage=5;writecmd('h3df7c80);completed();`CHECK(skips==16384)
        stage=6;writecmd('h7c001c0);wait(kr);tick();kv=1;kd=16'hf123;kl=0;tick();kd=16'hd4e5;kl=1;tick();kv=0;kl=0;`CHECK(dut.cfg_response==10)
        arv=1;#1;`CHECK(arr) tick();arv=0;`CHECK(rv && rd=={4'ha,wd[27:0]}) tick();
        stage=7;writecmd('h3c20a70);loadparams(2304);completed();`CHECK(consumed==16384 && results==16384)
        $display("PREFIX dirty-projection kernel early TLAST=A; zero RB/FB writes during bad packet; old RB words stored=%0d correctly consumed=%0d residual results=%0d",skips,consumed,results);end
        $fclose(wbin);$display("PASS full-RTL prefix writes=32768");$finish;end
    initial begin #60000000;$fatal(1,"prefix watchdog, status %h",dut.cfg_response);end
endmodule


