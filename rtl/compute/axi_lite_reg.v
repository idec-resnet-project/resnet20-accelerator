module axi_lite_reg #(
    parameter AXI_LITE_ADDR_WIDTH = 32,
    parameter AXI_LITE_DATA_WIDTH = 32,
    parameter DEFAULT             = 0,              
    parameter [31:0] ADDR_CONFIG  = 32'h6000_0000,  
    parameter [31:0] ADDR_MASK    = 32'h0000_0FFF   
) (
    input  wire                             s_axi_aclk,
    input  wire                             s_axi_aresetn,

    input  wire [AXI_LITE_ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [2:0]                       s_axi_awprot,   
    input  wire                             s_axi_awvalid,
    output wire                             s_axi_awready,

    input  wire [AXI_LITE_DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [AXI_LITE_DATA_WIDTH/8-1:0] s_axi_wstrb,
    input  wire                             s_axi_wvalid,
    output wire                             s_axi_wready,

    output reg  [1:0]                       s_axi_bresp,
    output reg                              s_axi_bvalid,
    input  wire                             s_axi_bready,

    input  wire [AXI_LITE_ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [2:0]                       s_axi_arprot,   
    input  wire                             s_axi_arvalid,
    output wire                             s_axi_arready,

    output reg  [AXI_LITE_DATA_WIDTH-1:0]   s_axi_rdata,
    output reg  [1:0]                       s_axi_rresp,
    output reg                              s_axi_rvalid,
    input  wire                             s_axi_rready,

    output wire [31:0]                      cfg_data,        
    output reg                              cfg_data_enable, 
    input  wire [3:0]                       cfg_response     
);

localparam [1:0] RESP_OKAY   = 2'b00;
localparam [1:0] RESP_SLVERR = 2'b10;

reg  [AXI_LITE_ADDR_WIDTH-1:0]   awaddr_q;   
reg  [AXI_LITE_DATA_WIDTH-1:0]   wdata_q;    
reg  [AXI_LITE_DATA_WIDTH/8-1:0] wstrb_q;
reg                              have_aw;    
reg                              have_w;     
reg  [31:0]                      reg_config; 

// ----------------------------------------------------------------------------
// Handshake · address check
// ----------------------------------------------------------------------------
wire aw_hs = s_axi_awvalid & s_axi_awready;
wire w_hs  = s_axi_wvalid  & s_axi_wready;
wire ar_hs = s_axi_arvalid & s_axi_arready;

wire waddr_hit = ((awaddr_q     & ADDR_MASK) == (ADDR_CONFIG & ADDR_MASK));
wire raddr_hit = ((s_axi_araddr & ADDR_MASK) == (ADDR_CONFIG & ADDR_MASK));

wire busy = ~cfg_response[3] & (cfg_response[2] | cfg_response[1]);

wire wr_commit = have_aw & have_w & ~s_axi_bvalid;
wire wr_ok     = waddr_hit & (wstrb_q == {(AXI_LITE_DATA_WIDTH/8){1'b1}}) & ~busy;


// ----------------------------------------------------------------------------
// Write channel
// ----------------------------------------------------------------------------
assign s_axi_awready = ~have_aw & ~s_axi_bvalid;
assign s_axi_wready  = ~have_w  & ~s_axi_bvalid;

always @(posedge s_axi_aclk) begin : WRITE_CHANNEL
    if (!s_axi_aresetn) begin
        have_aw         <= 1'b0;
        have_w          <= 1'b0;
        awaddr_q        <= {AXI_LITE_ADDR_WIDTH{1'b0}};
        wdata_q         <= {AXI_LITE_DATA_WIDTH{1'b0}};
        wstrb_q         <= {(AXI_LITE_DATA_WIDTH/8){1'b0}};
        s_axi_bvalid    <= 1'b0;
        s_axi_bresp     <= RESP_OKAY;
        reg_config      <= DEFAULT;
        cfg_data_enable <= 1'b0;
    end else begin
        cfg_data_enable <= 1'b0;                    

        if (aw_hs) begin                           
            awaddr_q <= s_axi_awaddr;
            have_aw  <= 1'b1;
        end
        if (w_hs) begin                            
            wdata_q <= s_axi_wdata;
            wstrb_q <= s_axi_wstrb;
            have_w  <= 1'b1;
        end

        if (wr_commit) begin                        
            have_aw      <= 1'b0;
            have_w       <= 1'b0;
            s_axi_bvalid <= 1'b1;
            if (wr_ok) begin
                s_axi_bresp     <= RESP_OKAY;
                reg_config      <= wdata_q[31:0];
                cfg_data_enable <= 1'b1;            
            end else begin
                s_axi_bresp     <= RESP_SLVERR;     
            end
        end else if (s_axi_bvalid & s_axi_bready) begin
            s_axi_bvalid <= 1'b0;                   
        end
    end
end

// ----------------------------------------------------------------------------
// Read channel
// ----------------------------------------------------------------------------
assign s_axi_arready = ~s_axi_rvalid;

always @(posedge s_axi_aclk) begin : READ_CHANNEL
    if (!s_axi_aresetn) begin
        s_axi_rvalid <= 1'b0;
        s_axi_rdata  <= {AXI_LITE_DATA_WIDTH{1'b0}};
        s_axi_rresp  <= RESP_OKAY;
    end else if (ar_hs) begin
        s_axi_rvalid <= 1'b1;
        if (raddr_hit) begin
            s_axi_rdata <= {cfg_response, reg_config[27:0]}; 
            s_axi_rresp <= RESP_OKAY;
        end else begin
            s_axi_rdata <= {AXI_LITE_DATA_WIDTH{1'b0}};
            s_axi_rresp <= RESP_SLVERR;
        end
    end else if (s_axi_rvalid & s_axi_rready) begin
        s_axi_rvalid <= 1'b0;
    end
end

assign cfg_data = reg_config;

endmodule
