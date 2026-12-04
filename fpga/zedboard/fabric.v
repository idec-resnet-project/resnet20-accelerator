// Two registers in one 8 KiB aperture. AXI4-Lite allows WVALID before AWVALID;
// the master holds WDATA until this slave has accepted its address and WREADY.
// PS 쪽에서는 CMD와 ROUTE가 보이고, DMA 쪽에서는 하나의 송신 스트림이 가속기 입력 세 개로 나뉜다.
module fabric (
 (* X_INTERFACE_PARAMETER="ASSOCIATED_BUSIF S_AXI:S_AXIS:M_AXIS, ASSOCIATED_RESET aresetn" *) input wire aclk,
 input wire aresetn,
 input wire [12:0] s_axi_awaddr, input wire [2:0] s_axi_awprot, input wire s_axi_awvalid, output wire s_axi_awready,
 input wire [31:0] s_axi_wdata, input wire [3:0] s_axi_wstrb, input wire s_axi_wvalid, output wire s_axi_wready,
 output wire [1:0] s_axi_bresp, output wire s_axi_bvalid, input wire s_axi_bready,
 input wire [12:0] s_axi_araddr, input wire [2:0] s_axi_arprot, input wire s_axi_arvalid, output wire s_axi_arready,
 output wire [31:0] s_axi_rdata, output wire [1:0] s_axi_rresp, output wire s_axi_rvalid, input wire s_axi_rready,
 input wire [15:0] s_axis_tdata, input wire [1:0] s_axis_tkeep, input wire s_axis_tlast, input wire s_axis_tvalid, output wire s_axis_tready,
 output wire [15:0] m_axis_tdata, output wire [1:0] m_axis_tkeep, output wire m_axis_tlast, output wire m_axis_tvalid, input wire m_axis_tready
);
 localparam CMD=13'h0, ROUTE=13'h1000;
 reg [1:0] route;
 reg packet;
 wire [2:0] ready;
 // Input contract: aligned int16_t samples, no partial words. Fail closed on bad TKEEP.
 // 두 바이트가 다 있는 워드만 선택된 입력으로 넘긴다. 마지막 워드를 실제로 넘길 때까지 packet을 유지한다.
 wire complete_word = &s_axis_tkeep;
 wire [2:0] v = (s_axis_tvalid && complete_word) ? (3'b001 << route) : 3'b0;
 assign s_axis_tready = ready[route] && complete_word;
 always @(posedge aclk) if (!aresetn) packet<=0; else if(s_axis_tvalid && s_axis_tready) packet<=!s_axis_tlast;
 wire awr,wr,bv,arr,rv; wire [1:0] br,rr; wire [31:0] rd;
 // 쓰기 주소와 데이터는 별개 채널이다. 주소 단계에서 CMD인지 ROUTE인지 기억해 데이터와 응답을 같은 곳으로 보낸다.
 localparam WADDR=0, WDATA=1, WRESP=2;
 reg [1:0] wstate; reg cmdw,routew,badw;
 wire cmd_aw=s_axi_awaddr==CMD;
 assign s_axi_awready= wstate==WADDR && (!cmd_aw || awr);
 assign s_axi_wready=wstate==WDATA && (!cmdw || wr);
 assign s_axi_bvalid=wstate==WRESP && (!cmdw || bv);
 assign s_axi_bresp=cmdw ? br : {badw,1'b0};
 always @(posedge aclk) begin
   if(!aresetn) begin wstate<=WADDR; route<=0; cmdw<=0; routew<=0; badw<=0; end
   else case(wstate)
    WADDR: if(s_axi_awvalid && s_axi_awready) begin cmdw<=cmd_aw; routew<=s_axi_awaddr==ROUTE; wstate<=WDATA; end
    WDATA: if(s_axi_wvalid && s_axi_wready) begin
      badw<=!routew;
      if(routew && |s_axi_wstrb) begin
        // 워드가 대기 중이거나 패킷을 보내는 도중에 목적지가 바뀌면 같은 패킷이 두 버퍼로 갈 수 있어 거부한다.
        if(s_axi_wstrb!=4'hf || s_axi_wdata>2 || packet || s_axis_tvalid) badw<=1;
        else route<=s_axi_wdata[1:0];
      end
      wstate<=WRESP;
    end
    WRESP: if(s_axi_bvalid && s_axi_bready) wstate<=WADDR;
   endcase
 end
 // CMD 읽기는 가속기의 응답을 전달한다. ROUTE 읽기는 주소를 받은 순간의 값을 저장해 응답이 수락될 때까지 유지한다.
 reg rbusy,cmdr,badr; reg [1:0] route_read;
 wire cmd_ar=s_axi_araddr==CMD;
 assign s_axi_arready=!rbusy && (!cmd_ar || arr);
 assign s_axi_rvalid=rbusy && (!cmdr || rv);
 assign s_axi_rresp=cmdr ? rr : {badr,1'b0};
 assign s_axi_rdata=cmdr ? rd : {30'b0,route_read};
 always @(posedge aclk) begin
   if(!aresetn) begin rbusy<=0; cmdr<=0; badr<=0; route_read<=0; end
   else if(s_axi_arvalid && s_axi_arready) begin rbusy<=1; cmdr<=cmd_ar; badr<=s_axi_araddr!=ROUTE; route_read<=s_axi_araddr==ROUTE ? route : 0; end
   else if(s_axi_rvalid && s_axi_rready) rbusy<=0;
 end
 // ROUTE는 이 래퍼에서만 쓴다. 가속기에는 CMD 접근과 선택된 입력의 valid만 전달하고 출력은 수신 DMA로 돌려보낸다.
 axi_bottleneck #(.BRAM_FEATRE_CAPACITY(14),.BRAM_KERNEL_CAPACITY(16),.BRAM_BIAS_CAPACITY(6)) accel (
 .s_axi_aclk(aclk),.s_axi_aresetn(aresetn),
 .s_axi_awaddr(32'h60000000),.s_axi_awprot(s_axi_awprot),.s_axi_awvalid(wstate==WADDR && s_axi_awvalid && cmd_aw),.s_axi_awready(awr),
 .s_axi_wdata(s_axi_wdata),.s_axi_wstrb(s_axi_wstrb),.s_axi_wvalid(wstate==WDATA && s_axi_wvalid && cmdw),.s_axi_wready(wr),
 .s_axi_bresp(br),.s_axi_bvalid(bv),.s_axi_bready(wstate==WRESP && cmdw && s_axi_bready),
 .s_axi_araddr(32'h60000000),.s_axi_arprot(s_axi_arprot),.s_axi_arvalid(!rbusy && s_axi_arvalid && cmd_ar),.s_axi_arready(arr),
 .s_axi_rdata(rd),.s_axi_rresp(rr),.s_axi_rvalid(rv),.s_axi_rready(rbusy && cmdr && s_axi_rready),
 .s_axis_feature_tdata(s_axis_tdata),.s_axis_feature_tvalid(v[0]),.s_axis_feature_tready(ready[0]),.s_axis_feature_tlast(s_axis_tlast),
 .s_axis_kernel_tdata(s_axis_tdata),.s_axis_kernel_tvalid(v[1]),.s_axis_kernel_tready(ready[1]),.s_axis_kernel_tlast(s_axis_tlast),
 .s_axis_bias_tdata(s_axis_tdata),.s_axis_bias_tvalid(v[2]),.s_axis_bias_tready(ready[2]),.s_axis_bias_tlast(s_axis_tlast),
 .m_axis_output_tdata(m_axis_tdata),.m_axis_output_tkeep(m_axis_tkeep),.m_axis_output_tlast(m_axis_tlast),.m_axis_output_tvalid(m_axis_tvalid),.m_axis_output_tready(m_axis_tready));
endmodule
