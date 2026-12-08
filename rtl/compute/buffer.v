module buffer #(
    parameter integer DEPTH    = 11,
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

// ----------------------------------------------------------------------------
// Memory
// ----------------------------------------------------------------------------
(* ram_style = "block" *) reg [BITWIDTH-1:0] mem [0:(2**DEPTH)-1];

// ----------------------------------------------------------------------------
// Init (simulation)
// ----------------------------------------------------------------------------
integer i;
initial begin
    doutb = {BITWIDTH{1'b0}};
    for (i = 0; i < 2**DEPTH; i = i + 1)
        mem[i] = {BITWIDTH{1'b0}};
end

// ----------------------------------------------------------------------------
// Write port
// ----------------------------------------------------------------------------
always @(posedge clka) begin
    if (wea)
        mem[addra] <= dina;
end

// ----------------------------------------------------------------------------
// Read port  (1-clock latency)
// ----------------------------------------------------------------------------
always @(posedge clkb) begin
    doutb <= mem[addrb];
end

endmodule
