`timescale 1ns/1ps
`define B tb_axi_bottleneck_toy
`define T `B.dut.u_top_bottleneck
`define C `T.u_controller
module wave_observer;
    typedef struct packed {
        logic [7:0] s;
        logic [3:0] r;
        logic w, en, tr;
        logic [31:0] cfg, latched;
        logic kh, bh, kd, bd, issue, re;
        logic [2:0] pipev;
        logic bad2, bad3, ie, pad;
        logic signed [9:0] row1, col1;
        logic [8:0] rd, wa;
        logic [15:0] din, wd;
        logic oe, cw;
        logic [15:0] brd;
        logic we, bank, rb, de, done, eof;
        logic [31:0] cnt, goal, idx;
        logic v, ready, last;
        logic [15:0] data;
    } sig_t;
    // Cycle counter and event markers
    int n = 0;
    int e0 = -10;
    int last_issue = -1;
    int last_write = -1;

    // Result counters
    int normal_done = 0;
    int cap = 0;
    int param = 0;
    int accepted = 0;
    int stalls = 0;
    logic [15:0] held;

    function automatic sig_t sample(); sig_t t;
        t.s=`C.state_now;t.r=`C.resp_state;t.w=`B.dut.u_axi_lite_reg.w_hs;t.en=`C.cfg_enable;t.tr=`C.cfg_transition;t.cfg=`C.cfg;t.latched=`C.cfg_update;
        t.kh=`C.dma_kernel_hk && `C.dma_kernel_last;t.bh=`C.dma_bias_hk && `C.dma_bias_last;t.kd=`C.kernel_done;t.bd=`C.bias_done;
        t.issue=`C.core_issue;t.re=`C.run_end;t.pipev={`C.slot_valid_s1,`C.slot_valid_s2,`C.slot_valid_s3};t.row1=`C.addr_in_row_s1;t.col1=`C.addr_in_col_s1;
        t.bad2=`C.feature_out_of_bounds_s2;t.bad3=`C.feature_out_of_bounds_s3;t.rd=`C.fmem_rd_addr;t.ie=`T.u_core.in_enable;t.pad=`C.feed_pad;t.din=`T.u_core.in_data;
        t.oe=`C.out_enable;t.cw=`C.core_result_write;t.brd=`T.fmem_rd_data[`C.fmem_rd_bank];t.we=`C.fmem_wr_en;t.bank=`C.fmem_wr_bank;t.rb=`C.rmem_wr_en;t.wa=`C.fmem_wr_addr;t.wd=`T.fmem_wr_data;t.de=`C.drain_end;t.done=`C.cmd_done;t.eof=`C.end_of_file;
        t.cnt=`C.cnt_output;t.goal=`C.expected_result_words;t.idx=`C.cnt_result;t.v=`B.output_axis.tvalid;t.ready=`B.output_axis.tready;t.last=`B.output_axis.tlast;t.data=`B.output_axis.tdata;return t;
    endfunction
    // Only the TB sink is driven: hold its READY low across two sample edges of the true final word.
    initial begin @(posedge `B.output_axis.tlast);force `B.output_axis.tready=0;repeat(2) @(posedge `B.clk);@(negedge `B.clk);#1ps;release `B.output_axis.tready;end
    always @(posedge `B.clk) begin : capture
        sig_t a,b; bit final_write;
        n++; if(`C.nrst===1) begin
            a=sample();final_write=(a.we || a.rb) && (a.s==8'h10 || a.s==8'h20) && a.cnt+1==a.goal;
            if(e0<0 && a.issue && a.latched[7:0]==8'h50) e0=n;
            #1ps;b=sample();
            if(a.s!=b.s || a.r!=b.r || a.w || a.en || a.kh || a.bh || a.eof)
                $display("WAVE CTRL %0d sr=%02h/%h>%02h/%h w=%b en/tr=%b%b>%b%b cfg=%08h>%08h update=%08h>%08h KB/BB.last_hk=%b%b done=%b%b>%b%b cmd_done=%b>%b eof=%b>%b",n,a.s,a.r,b.s,b.r,a.w,a.en,a.tr,b.en,b.tr,a.cfg,b.cfg,a.latched,b.latched,a.kh,a.bh,a.kd,a.bd,b.kd,b.bd,a.done,b.done,a.eof,b.eof);
            if(a.w && ({b.en,b.tr}!==2'b11 || b.latched!==a.latched)) $fatal(1,"write and decode coincided");
            if(a.s==1 && a.tr) begin cap++;if(b.s!==2 || b.latched!==a.cfg) $fatal(1,"CMD latch");end
            if(a.s==8 && b.s==16) begin param++;if({a.kd,a.bd,b.r}!==6'b11_0100) $fatal(1,"RUN before done");end
            if(e0>0 && n-e0 inside {[0:4]}) begin
                $display("WAVE PAD E%0d n=%0d issue=%b v123=%b>%b row1,col1.post=%0d,%0d bad23=%b%b>%b%b rd=%0d ie/pad=%b%b>%b%b data=%04h>%04h FB.rd=%04h>%04h",n-e0,n,a.issue,a.pipev,b.pipev,$signed(b.row1),$signed(b.col1),a.bad2,a.bad3,b.bad2,b.bad3,a.rd,a.ie,a.pad,b.ie,b.pad,a.din,b.din,a.brd,b.brd);
                case(n-e0)
                    0: if({b.pipev,b.row1,b.col1}!=={3'b100,-10'sd1,-10'sd1}) $fatal(1,"S1");
                    1: if({b.pipev,b.bad2}!==4'b1101) $fatal(1,"S2");
                    2: if({b.pipev,b.bad3}!==4'b1111) $fatal(1,"S3");
                    3: if({a.pipev[0],a.bad3,a.rd,b.ie,b.pad}!=={2'b11,9'd0,2'b11}) $fatal(1,"BRAM");
                    4: if({a.ie,a.pad,a.din}!=={2'b11,16'h0}) $fatal(1,"core");
                endcase
            end
            if(a.re) last_issue=n;
            if(final_write) last_write=n;
            if(a.re || final_write || a.de || (a.latched[7:0]==8'h50 && n-last_issue==35))
                $display("WAVE TAIL %0d op=%02h issue+%0d sr=%02h/%h>%02h/%h run_end=%b out_en=%b>%b core_write=%b>%b fb/rb=%b%b bank=%b addr=%0d data=%04h count=%0d>%0d goal=%0d drain_end=%b>%b cmd_done=%b>%b",n,a.latched[7:0],n-last_issue,a.s,a.r,b.s,b.r,a.re,a.oe,b.oe,a.cw,b.cw,a.we,a.rb,a.bank,a.wa,a.wd,a.cnt,b.cnt,a.goal,a.de,b.de,a.done,b.done);
            if(a.latched[7:0]==8'h50 && (final_write || a.de) && n-last_issue!=(a.de?37:36)) $fatal(1,"conv tail latency");
            if(a.latched[7:0]==8'h50 && n-last_issue==35 && {a.oe,b.oe}!==2'b01) $fatal(1,"E35");
            if(a.de) begin if(last_write!=n-1 || last_write<=last_issue || b.s!==(a.latched[1]?8'h40:8'h01) || b.r!==(a.latched[1]?4'h6:4'h1)) $fatal(1,"tail");if(a.latched[7:0]==8'h50) normal_done++;end
            if(a.v || a.eof || (a.s==8'h40 && b.v)) $display("WAVE OUT %0d sr=%02h/%h>%02h/%h VRL=%b%b%b>%b%b%b idx=%0d>%0d data=%04h>%04h done=%b>%b eof=%b>%b",n,a.s,a.r,b.s,b.r,a.v,a.ready,a.last,b.v,b.ready,b.last,a.idx,b.idx,a.data,b.data,a.done,b.done,a.eof,b.eof);
            if(a.v && a.last && !a.ready) begin if(stalls && held!==a.data) $fatal(1,"unstable final word");held=a.data;stalls++;if({b.s,b.r,b.v,b.last,b.done,b.eof,b.idx,b.data}!=={8'h40,4'h6,2'b11,2'b00,a.idx,held}) $fatal(1,"stall state");end
            if(a.v && a.ready) begin accepted++;if(a.last && (a.data!==held || stalls!=2 || {a.done,b.s,b.r,b.eof}!=={1'b1,8'h01,4'h1,1'b1})) $fatal(1,"last accept");end
            if(a.eof) begin if(cap!=5 || param!=4 || accepted!=3 || normal_done!=1 || e0<0 || b.eof!==0) $fatal(1,"coverage");$display("WAVE_PASS cfg=%0d param=%0d pad=1 conv_tail=%0d logits=%0d last_stall=%0d",cap,param,normal_done,accepted,stalls);end
        end
    end
endmodule
`undef C
`undef T
`undef B




