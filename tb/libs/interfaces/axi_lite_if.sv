interface axi_lite_if (
    input logic clk,
    input logic nrst
);
    // Test-controlled reset request
    // 테스트는 1로 리셋을 요청하고, top에서 이를 반전해 DUT의 active-low nrst에 연결한다.
    logic reset_request = 1;

    // Write address
    logic [31:0] awaddr;
    logic [2:0]  awprot;
    logic        awvalid;
    logic        awready;

    // Write data
    // 쓰기 주소(AW)와 데이터(W)는 서로 다른 클럭에 수락될 수 있다. 완료 응답은 B 채널에서 받는다.
    logic [31:0] wdata;
    logic [3:0]  wstrb;
    logic        wvalid;
    logic        wready;

    // Write response
    logic [1:0] bresp;
    logic       bvalid;
    logic       bready;

    // Read address
    logic [31:0] araddr;
    logic [2:0]  arprot;
    logic        arvalid;
    logic        arready;

    // Read data and response
    logic [31:0] rdata;
    logic [1:0]  rresp;
    logic        rvalid;
    logic        rready;
endinterface
