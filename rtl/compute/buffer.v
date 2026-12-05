// 쓰기 포트 A와 동기 읽기 포트 B가 한 메모리를 공유한다. DEPTH는 워드 수가 아니라 주소 비트 수다.
module buffer #(
    parameter integer DEPTH    = 11,  // Address bits. Capacity is 2**DEPTH words.
    parameter integer BITWIDTH = 16
)(
    input  wire                clka,
    input  wire                wea,
    input  wire [DEPTH-1:0]    addra,
    input  wire [BITWIDTH-1:0] dina,
    input  wire                clkb,
    input  wire [DEPTH-1:0]    addrb,
    output reg  [BITWIDTH-1:0] doutb
);

    // ----------------------------------------
    // 선언
    // ----------------------------------------
    // 기본 DEPTH=11이면 주소 0~2047에 16비트 워드 2,048개를 둔다.
    localparam integer WORD_COUNT = 2 ** DEPTH;

    (* ram_style = "block" *)
    reg  [BITWIDTH-1:0] mem [0:WORD_COUNT-1];
    integer             i;

    // ----------------------------------------
    // 메모리
    // ----------------------------------------
    // 초기값만 0으로 채운다. 실행 중 리셋으로 메모리를 지우는 경로는 없다.
    initial begin
        doutb = {BITWIDTH{1'b0}};
        for (i = 0; i < WORD_COUNT; i = i + 1) begin
            mem[i] = {BITWIDTH{1'b0}};
        end
    end

    always @(posedge clka) begin
        // clka 상승 에지에 wea=1이면 A 주소 한 곳만 바꾼다. 0이면 기존 워드를 그대로 둔다.
        if (wea) begin
            mem[addra] <= dina;
        end
    end

    // With independent clocks, avoid overlapping reads and writes to the same address.
    // B 포트는 clkb 상승 에지에서 읽은 값을 보관하므로, 주소를 바꿔도 doutb는 즉시 바뀌지 않는다.
    always @(posedge clkb) begin
        // B에는 읽기 허용 신호가 없다. 두 포트가 같은 주소를 동시에 읽고 쓸 때의 값에는 의존하지 않는다.
        doutb <= mem[addrb];
    end

endmodule
