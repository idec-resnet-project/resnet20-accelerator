// CPU가 0x60000000에 명령을 쓰고 같은 주소에서 컨트롤러 상태와 명령 하위 28비트를 읽는다.
module axi_lite_reg #(
    parameter AXI_LITE_ADDR_WIDTH = 32,
    parameter AXI_LITE_DATA_WIDTH = 32,
    parameter DEFAULT = 0
) (
    // AXI4-Lite slave clock and active-low reset
    input  wire                             s_axi_aclk,
    input  wire                             s_axi_aresetn,

    // Write address
    input  wire [AXI_LITE_ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [2:0]                       s_axi_awprot,
    input  wire                             s_axi_awvalid,
    output wire                             s_axi_awready,

    // Write data
    input  wire [AXI_LITE_DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [AXI_LITE_DATA_WIDTH/8-1:0] s_axi_wstrb,
    input  wire                             s_axi_wvalid,
    output wire                             s_axi_wready,

    // Write response
    output wire [1:0]                       s_axi_bresp,
    output wire                             s_axi_bvalid,
    input  wire                             s_axi_bready,

    // Read address
    input  wire [AXI_LITE_ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [2:0]                       s_axi_arprot,
    input  wire                             s_axi_arvalid,
    output wire                             s_axi_arready,

    // Read data and response
    output wire [AXI_LITE_DATA_WIDTH-1:0]   s_axi_rdata,
    output wire [1:0]                       s_axi_rresp,
    output wire                             s_axi_rvalid,
    input  wire                             s_axi_rready,

    // Command register value, one-clock write pulse, controller status
    output wire [31:0]                      cfg_data,
    output reg                              cfg_write,   // 1 clock after a command write
    input  wire [3:0]                       cfg_status   // returned in [31:28] on read
);

    // No protection classes are distinguished by this command/status peripheral.
    // Commands are atomic: full strobe commits; zero is OKAY/no-op; partial is SLVERR/no-op.

    //------------------------Parameter----------------------
    localparam
        //register address
        ADDR_CONFIG 				    = 32'h60000000,

        //Write Channel state 
        WRIDLE                  = 2'd0,
        WRDATA                  = 2'd1,
        WRRESP                  = 2'd2,
        //Read Channel state 
        RDIDLE                  = 2'd0,
        RDDATA                  = 2'd1,
        // Cntl/Sts state
        IDLE					= 2'd0,
        SEND 					= 2'd1,
        CHECK					= 2'd2;

    //------------------------Local signal-------------------
    reg  [1:0]                    			wstate;
    reg  [1:0]                    			wnext;
    reg  [AXI_LITE_ADDR_WIDTH-1:0]          waddr;
    wire                          			aw_hs;
    wire                          			w_hs;
    reg  [1:0]                    			rstate;
    reg  [1:0]                    			rnext;
    reg  [31:0]                   			rdata;
    wire                          			ar_hs;
    wire [AXI_LITE_ADDR_WIDTH-1:0]          raddr;
    reg [31:0] reg_config = 0;

    //------------------------AXI read fsm-------------------
    // 읽기 주소를 수락할 때 값을 저장해 두므로 RREADY를 기다리는 동안 상태가 바뀌어도 응답 데이터는 유지된다.
    assign s_axi_arready = s_axi_aresetn && (rstate == RDIDLE);
    assign s_axi_rdata   = rdata;
    assign s_axi_rresp   = 2'b00;  // OKAY
    assign s_axi_rvalid  = (rstate == RDDATA);
    assign ar_hs   = s_axi_arvalid & s_axi_arready;
    assign raddr   = s_axi_araddr[AXI_LITE_ADDR_WIDTH-1:0];

    // rstate
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn)
            rstate <= RDIDLE;
        else 
            rstate <= rnext;
    end

    // rnext
    always @(*) begin
        case (rstate)
            RDIDLE:
                if (s_axi_arvalid)
                    rnext = RDDATA;
                else
                    rnext = RDIDLE;
            RDDATA:
                if (s_axi_rready & s_axi_rvalid)
                    rnext = RDIDLE;
                else
                    rnext = RDDATA;
            default:
                rnext = RDIDLE;
        endcase
    end

    // rdata
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn)
            rdata <= 0;
        else if (ar_hs) begin
            case (raddr)
                ADDR_CONFIG: 
                    // 새 명령을 넘기는 클럭에는 컨트롤러가 아직 이전 DONE을 내므로 새 명령과 함께 반환하지 않는다.
                    rdata <= {(cfg_write && cfg_status == 4'h1) ? 4'h0 : cfg_status, reg_config[27:0]};
                default : 
                    rdata <= 0;
            endcase
        end
    end

    //------------------------AXI write fsm------------------
    // 쓰기 주소를 먼저 저장한 뒤 데이터를 받는다. BREADY로 응답이 수락되기 전에는 다음 주소를 받지 않는다.
    assign s_axi_awready = s_axi_aresetn && (wstate == WRIDLE);
    assign s_axi_wready  = (wstate == WRDATA);
    reg partial_error;
    wire config_write = w_hs && (waddr == ADDR_CONFIG);
    wire full_strobe = &s_axi_wstrb;
    assign s_axi_bresp   = partial_error ? 2'b10 : 2'b00;
    assign s_axi_bvalid  = (wstate == WRRESP);
    assign aw_hs   = s_axi_awvalid & s_axi_awready;
    assign w_hs    = s_axi_wvalid & s_axi_wready;

    // wstate
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn)
            wstate <= WRIDLE;
        else 
            wstate <= wnext;
    end

    // wnext
    always @(*) begin
        case (wstate)
            WRIDLE:
                if (s_axi_awvalid)
                    wnext = WRDATA;
                else
                    wnext = WRIDLE;
            WRDATA:
                if (s_axi_wvalid)
                    wnext = WRRESP;
                else
                    wnext = WRDATA;
            WRRESP:
                if (s_axi_bready)
                    wnext = WRIDLE;
                else
                    wnext = WRRESP;
            default:
                wnext = WRIDLE;
        endcase
    end

    // waddr
    always @(posedge s_axi_aclk) begin
        if (aw_hs)
            waddr <= s_axi_awaddr[AXI_LITE_ADDR_WIDTH-1:0];
    end

    // internal registers 

    // The pulse follows the register update, so cfg_data is already new.
    // 모든 바이트가 선택된 명령 쓰기만 레지스터를 갱신하고 cfg_write를 한 클럭 올린다.
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn)
            cfg_write <= 1'b0;
        else
            cfg_write <= config_write && full_strobe;
    end

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            reg_config <= DEFAULT;
        end
        else if (config_write && full_strobe) begin
            reg_config <= s_axi_wdata;
        end
        else begin
            reg_config <= reg_config;
        end
    end   

    // 명령 주소에서 일부 바이트만 선택하면 SLVERR, 아무 바이트도 선택하지 않으면 변경 없이 OKAY를 반환한다.
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) partial_error <= 1'b0;
        else if (w_hs) partial_error <= config_write && (|s_axi_wstrb) && !full_strobe;
    end

    assign cfg_data = reg_config;

endmodule
