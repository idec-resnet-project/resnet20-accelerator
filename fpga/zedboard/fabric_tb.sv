`timescale 1ns/1ps
module fabric_tb;
reg aclk=0, aresetn=0; always #5 aclk=~aclk;
reg [12:0] s_axi_awaddr,s_axi_araddr; reg [2:0] s_axi_awprot=0,s_axi_arprot=0; reg s_axi_awvalid=0,s_axi_arvalid=0,s_axi_wvalid=0,s_axi_bready=0,s_axi_rready=0; wire s_axi_awready,s_axi_arready,s_axi_wready,s_axi_bvalid,s_axi_rvalid; wire [1:0] s_axi_bresp,s_axi_rresp; reg [31:0] s_axi_wdata; reg [3:0] s_axi_wstrb; wire [31:0] s_axi_rdata;
reg [15:0] s_axis_tdata=16'h9876; reg [1:0] s_axis_tkeep=3; reg s_axis_tlast=0,s_axis_tvalid=0,m_axis_tready=0; wire s_axis_tready,m_axis_tlast,m_axis_tvalid; wire [15:0] m_axis_tdata; wire [1:0] m_axis_tkeep;
fabric dut(.*);
task write_reg(input int a,d,s,resp);
 @(negedge aclk); s_axi_wdata=d; s_axi_wstrb=s; s_axi_wvalid=1; // data before address
 repeat(2) @(negedge aclk); s_axi_awaddr=a; s_axi_awvalid=1; do @(posedge aclk); while (!s_axi_awready);
 @(negedge aclk); s_axi_awvalid=0; do @(posedge aclk); while (!s_axi_wready);
 @(negedge aclk); s_axi_wvalid=0; repeat(3) begin @(posedge aclk); if (!s_axi_bvalid || s_axi_bresp!==resp[1:0]) $fatal(1,"BRESP %h",a); end
 @(negedge aclk); s_axi_bready=1; @(negedge aclk); s_axi_bready=0;
endtask
task read_reg(input int a,resp,d,mask);
 @(negedge aclk); s_axi_araddr=a; s_axi_arvalid=1; do @(posedge aclk); while(!s_axi_arready);
 @(negedge aclk); s_axi_arvalid=0; repeat(3) begin @(posedge aclk); if(!s_axi_rvalid || s_axi_rresp!==resp[1:0] || (s_axi_rdata & mask)!==d) $fatal(1,"read %h got %h resp %d",a,s_axi_rdata,s_axi_rresp); end
 @(negedge aclk); s_axi_rready=1; @(negedge aclk); s_axi_rready=0;
endtask
localparam INPUT_CMD=32'h00871c01, SKIP_CMD=32'h00c001c0;
int failures=0;

task send_packet(input int words);
 for(int i=0;i<words;i++) begin
   @(negedge aclk); s_axis_tdata=0; s_axis_tvalid=1; s_axis_tlast=(i==words-1);
   do @(posedge aclk); while(s_axis_tready!==1);
 end
 @(negedge aclk); s_axis_tvalid=0; s_axis_tlast=0;
endtask

task wait_done(input int cmd);
 bit done;
 // 다음 층의 명령은 실제 버스 읽기에서 현재 층의 DONE을 확인한 뒤에만 보낸다.
 do begin
   @(negedge aclk); s_axi_araddr=0; s_axi_arvalid=1;
   do @(posedge aclk); while(!s_axi_arready);
   @(negedge aclk); s_axi_arvalid=0; s_axi_rready=1;
   @(posedge aclk); if(s_axi_rvalid!==1 || s_axi_rresp!==0 || s_axi_rdata[31]!==0 || s_axi_rdata[27:0]!==cmd[27:0])
     $fatal(1,"command %h status %h",cmd,s_axi_rdata);
   done=(s_axi_rdata[31:28]===4'h1);
   @(negedge aclk); s_axi_rready=0;
 end while(!done);
endtask

task start_skip_and_read;
 @(negedge aclk); s_axi_awaddr=0; s_axi_awvalid=1; do @(posedge aclk); while(!s_axi_awready);
 @(negedge aclk); s_axi_awvalid=0; s_axi_wdata=SKIP_CMD; s_axi_wstrb=15; s_axi_wvalid=1;
 do @(posedge aclk); while(!s_axi_wready);
 // 쓰기 응답 수락과 같은 에지에 읽어야 컨트롤러의 이전 DONE이 남는 한 클럭을 검사할 수 있다.
 @(negedge aclk); s_axi_wvalid=0; s_axi_bready=1; s_axi_arvalid=1; s_axi_araddr=0;
 @(posedge aclk); if({s_axi_bvalid,s_axi_arready,s_axi_bresp}!==4'b1100) $fatal(1,"B/AR did not coincide");
 @(negedge aclk); s_axi_bready=0; s_axi_arvalid=0;
 repeat(3) begin
   @(posedge aclk); if(s_axi_rvalid!==1 || s_axi_rresp!==0 || s_axi_rdata!==SKIP_CMD) begin
     $display("FAIL B/AR snapshot: got %h expected %h",s_axi_rdata,SKIP_CMD); failures++;
   end
 end
 @(negedge aclk); s_axi_rready=1; @(negedge aclk); s_axi_rready=0;
endtask

task toy_output;
 write_reg(0,INPUT_CMD,15,0); send_packet(192); wait_done(INPUT_CMD);
 start_skip_and_read();
 for(int layer=1;layer<=4;layer++) begin
   int cmd, kernels, biases;
   case(layer)
     1: begin cmd=SKIP_CMD;     kernels=12;  biases=4; end
     2: begin cmd=32'h0c20b50; kernels=108; biases=4; end
     3: begin cmd=32'h0c20a74; kernels=144; biases=4; end
     4: begin cmd=32'h0800042; kernels=12;  biases=3; end
   endcase
   if(layer!=1) write_reg(0,cmd,15,0);
   write_reg('h1000,1,15,0); send_packet(kernels);
   write_reg('h1000,2,15,0); send_packet(biases);
   if(layer!=4) wait_done(cmd);
 end
 do @(negedge aclk); while(m_axis_tvalid!==1);
endtask

task check_reset_valid(input string phase);
 if(m_axis_tvalid!==0) begin $display("FAIL reset %s: VALID=%b",phase,m_axis_tvalid); failures++; end
endtask

initial begin
 repeat(5) @(negedge aclk); aresetn=1;
 read_reg('h1000,0,0,-1); write_reg(0,'h000005a5,15,0); read_reg(0,0,'h5a5,'hfffffff);
 write_reg(0,'hfff,1,2); read_reg(0,0,'h5a5,'hfffffff); write_reg(4,9,15,2); read_reg(4,2,0,-1);
 for(int i=0;i<3;i++) begin
   write_reg('h1000,i,15,0); read_reg('h1000,0,i,-1);
   @(negedge aclk); force dut.ready=0; s_axis_tvalid=1; #1; if(dut.v!==(3'b1<<i) || s_axis_tready!==0) $fatal;
   write_reg('h1000,0,15,2); force dut.ready=7; @(posedge aclk); @(negedge aclk); s_axis_tvalid=0;
   write_reg('h1000,0,15,2); @(negedge aclk); s_axis_tvalid=1; s_axis_tlast=1; @(posedge aclk); @(negedge aclk); s_axis_tvalid=0; s_axis_tlast=0;
 end
 write_reg('h1000,3,15,2); write_reg('h1000,1,3,2); write_reg('h1000,1,0,0); read_reg('h1000,0,2,-1);
 s_axis_tvalid=1; s_axis_tkeep=1; #1; if (s_axis_tready || dut.v!=0) $fatal;
 // 앞의 라우팅 단위 검사에서 강제한 ready를 풀어 아래 두 번의 실행은 실제 DMA 핸드셰이크만 사용한다.
 release dut.ready; @(negedge aclk); s_axis_tvalid=0; s_axis_tkeep=3; aresetn=0;
 repeat(4) @(negedge aclk); aresetn=1; repeat(3) @(negedge aclk);
 toy_output();
 repeat(3) begin @(negedge aclk); if({m_axis_tvalid,m_axis_tlast,m_axis_tkeep,m_axis_tdata}!=={1'b1,1'b0,2'b11,16'b0}) $fatal(1,"held beat"); end
 // 한 에지만 리셋한 뒤 바로 풀어, 외부 리셋만 조합 게이트했을 때 되살아나는 이전 beat도 잡는다.
 aresetn=0; #1; check_reset_valid("assert");
 @(posedge aclk); check_reset_valid("sampled low");
 @(negedge aclk); aresetn=1; #1; check_reset_valid("release");
 repeat(4) begin @(posedge aclk); check_reset_valid("restart"); end
 read_reg(0,0,0,-1); read_reg('h1000,0,0,-1);
 toy_output(); m_axis_tready=1;
 for(int beat=0;beat<3;beat++) begin
   do @(posedge aclk); while(m_axis_tvalid!==1);
   if(m_axis_tlast!==(beat==2) || m_axis_tdata!==0 || m_axis_tkeep!==3) $fatal(1,"restart beat %0d",beat);
 end
 @(negedge aclk); m_axis_tready=0; wait_done(32'h0800042);
 if(failures) $fatal(1,"%0d directed checks failed",failures);
 $display("PASS fabric: decode / strobes / routing / simultaneous B+AR snapshot / held VALID reset+release / restarted 3-beat result and DONE"); $finish;
end
initial begin #1000000; $fatal(1,"test timed out"); end
endmodule
