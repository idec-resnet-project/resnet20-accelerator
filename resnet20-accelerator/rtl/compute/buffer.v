module buffer #(
    parameter integer DEPTH      = 11,
    parameter integer BITWIDTH   = 16,
    parameter integer WORD_COUNT = (1 << DEPTH)
)(
    input  wire                clka,
    input  wire                wea,
    input  wire [DEPTH-1:0]    addra,
    input  wire [BITWIDTH-1:0] dina,
    input  wire                clkb,
    input  wire [DEPTH-1:0]    addrb,
    output wire [BITWIDTH-1:0] doutb
);

generate
    // [SECTION 1] Split the 36864-word Kernel Buffer into two BRAM banks
    // This branch is used only by the 16-bit, 16-address-bit Kernel Buffer
    if (DEPTH == 16 && BITWIDTH == 16 && WORD_COUNT == 36864) begin : g_kernel_banks
        localparam integer LOW_WORDS  = 32768;
        localparam integer HIGH_WORDS = 4096;

        (* ram_style = "block" *) reg [BITWIDTH-1:0] mem_low  [0:LOW_WORDS-1];
        (* ram_style = "block" *) reg [BITWIDTH-1:0] mem_high [0:HIGH_WORDS-1];

        reg [BITWIDTH-1:0] low_read_data;
        reg [BITWIDTH-1:0] high_read_data;
        reg                read_high_q;
        integer i;

        initial begin
            low_read_data  = {BITWIDTH{1'b0}};
            high_read_data = {BITWIDTH{1'b0}};
            read_high_q    = 1'b0;
            for (i = 0; i < LOW_WORDS; i = i + 1)
                mem_low[i] = {BITWIDTH{1'b0}};
            for (i = 0; i < HIGH_WORDS; i = i + 1)
                mem_high[i] = {BITWIDTH{1'b0}};
        end

        // Write port A uses the original clock and external address
        always @(posedge clka) begin
            if (wea) begin
                if (!addra[15])
                    mem_low[addra[14:0]] <= dina;
                else if (addra[14:12] == 3'b000)
                    mem_high[addra[11:0]] <= dina;
            end
        end

        // Read port B retains one synchronous read cycle
        // The registered bank select matches the registered RAM outputs
        always @(posedge clkb) begin
            low_read_data  <= mem_low[addrb[14:0]];
            high_read_data <= mem_high[addrb[11:0]];
            read_high_q    <= addrb[15];
        end

        assign doutb = read_high_q ? high_read_data : low_read_data;

    end else begin : g_regular
        // [SECTION 2] Keep all other Buffer instances unchanged
        (* ram_style = "block" *) reg [BITWIDTH-1:0] mem [0:WORD_COUNT-1];
        reg [BITWIDTH-1:0] read_data;
        integer i;

        initial begin
            read_data = {BITWIDTH{1'b0}};
            for (i = 0; i < WORD_COUNT; i = i + 1)
                mem[i] = {BITWIDTH{1'b0}};
        end

        always @(posedge clka) begin
            if (wea)
                mem[addra] <= dina;
        end

        always @(posedge clkb) begin
            read_data <= mem[addrb];
        end

        assign doutb = read_data;
    end
endgenerate

endmodule
