module buffer #(
    parameter integer DEPTH    = 11,  // Address bits.
    parameter integer BITWIDTH = 16,
    parameter integer WORDS    = 0    // Stored words. 0 (or >= 2**DEPTH) -> 2**DEPTH
)(
    input  wire                clka,
    input  wire                wea,
    input  wire [DEPTH-1:0]    addra,
    input  wire [BITWIDTH-1:0] dina,
    input  wire                clkb,
    input  wire [DEPTH-1:0]    addrb,
    output reg  [BITWIDTH-1:0] doutb
);

localparam integer FULL       = 2 ** DEPTH;
localparam integer WORD_COUNT = ((WORDS <= 0) || (WORDS >= FULL)) ? FULL : WORDS;
localparam integer LO_WORDS   = FULL / 2;                 // lower bank : addr < 2**(DEPTH-1)
localparam integer SPLIT      = (WORD_COUNT < FULL) && (WORD_COUNT > LO_WORDS);

integer i;

generate
if (!SPLIT) begin : g_single
    // power-of-2 depth (or depth <= half) : one array, same as before
    (* ram_style = "block" *) reg [BITWIDTH-1:0] mem [0:WORD_COUNT-1];

    initial begin
        doutb = {BITWIDTH{1'b0}};
        for (i = 0; i < WORD_COUNT; i = i + 1) mem[i] = {BITWIDTH{1'b0}};
    end

    always @(posedge clka) begin
        if (wea) mem[addra] <= dina;
    end

    // With independent clocks, avoid overlapping reads and writes to the same address.
    always @(posedge clkb) begin
        doutb <= mem[addrb];
    end
end else begin : g_split
    // Non power-of-2 depth (ex. kernel 36,864 = 32,768 + 4,096).
    // Vivado maps one 36,864-deep array as if it were 65,536 deep (32 RAMB36).
    // Two power-of-2 banks -> 16 + 2 = 18 RAMB36.
    localparam integer HI_WORDS = WORD_COUNT - LO_WORDS;

    (* ram_style = "block" *) reg [BITWIDTH-1:0] mem_lo [0:LO_WORDS-1];
    (* ram_style = "block" *) reg [BITWIDTH-1:0] mem_hi [0:HI_WORDS-1];
    reg [BITWIDTH-1:0] dout_lo, dout_hi;
    reg                sel_hi;   // registered with the read -> picks the bank one cycle later

    initial begin
        dout_lo = {BITWIDTH{1'b0}};
        dout_hi = {BITWIDTH{1'b0}};
        sel_hi  = 1'b0;
        for (i = 0; i < LO_WORDS; i = i + 1) mem_lo[i] = {BITWIDTH{1'b0}};
        for (i = 0; i < HI_WORDS; i = i + 1) mem_hi[i] = {BITWIDTH{1'b0}};
    end

    always @(posedge clka) begin
        if (wea && !addra[DEPTH-1]) mem_lo[addra[DEPTH-2:0]] <= dina;
        if (wea &&  addra[DEPTH-1]) mem_hi[addra[DEPTH-2:0]] <= dina;
    end

    always @(posedge clkb) begin
        dout_lo <= mem_lo[addrb[DEPTH-2:0]];
        dout_hi <= mem_hi[addrb[DEPTH-2:0]];
        sel_hi  <= addrb[DEPTH-1];
    end

    always @(*) doutb = sel_hi ? dout_hi : dout_lo;
end
endgenerate

endmodule
