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

localparam integer WORD_COUNT = 2 ** DEPTH;

(* ram_style = "block" *) reg [BITWIDTH-1:0] mem [0:WORD_COUNT-1];
integer i;

// 초기값만 0으로 채운다. 실행 중 리셋으로 메모리를 지우는 경로는 없다.
initial begin
    doutb = {BITWIDTH{1'b0}};
    for (i = 0; i < WORD_COUNT; i = i + 1) begin
        mem[i] = {BITWIDTH{1'b0}};
    end
end

always @(posedge clka) begin
    if (wea) begin
        mem[addra] <= dina;
    end
end

// With independent clocks, avoid overlapping reads and writes to the same address.
// B 포트는 clkb 상승 에지에서 읽은 값을 보관하므로, 주소를 바꿔도 doutb는 즉시 바뀌지 않는다.
always @(posedge clkb) begin
    doutb <= mem[addrb];
end

endmodule
