interface axis_if (
    input logic clk,
    input logic nrst
);
    // Payload and packet boundary
    logic [15:0] tdata;
    // TKEEP의 두 비트는 각각 한 바이트를 가리킨다. 이 TB는 16비트 워드 전체가 유효할 때 2'b11을 기대한다.
    logic [1:0]  tkeep;
    logic        tlast;

    // Handshake
    // 상승 에지에 TVALID와 TREADY가 모두 1이어야 한 워드를 센다. TLAST도 이때 수락된 워드에 붙는다.
    logic tvalid;
    logic tready;
endinterface
