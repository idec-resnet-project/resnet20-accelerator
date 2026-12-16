// Hyunkeon (2026.12.16)
module banks_kmem #(
    parameter integer BITWIDTH   = 16,
    parameter integer ADDR_WIDTH = 16,
    parameter integer WORDS      = 36864,
    parameter integer PARALLEL_N = 9
)(
    input  wire                  clk,
    input  wire                  nrst,
    input  wire                  wr_enable,
    input  wire [ADDR_WIDTH-1:0] wr_addr,
    input  wire [BITWIDTH-1:0]   wr_data,
    input  wire                  rd_parallel,
    input  wire [ADDR_WIDTH-1:0] rd_addr,
    output wire [BITWIDTH-1:0]   rd_data [0:PARALLEL_N-1]
);

    localparam integer CAPACITY   = (WORDS == 0) ? (1 << ADDR_WIDTH) : WORDS;
    localparam integer BANK_DEPTH = (CAPACITY + PARALLEL_N - 1) / PARALLEL_N;
    localparam integer BANK_BITS  = (PARALLEL_N > 1) ? $clog2(PARALLEL_N) : 1;
    localparam integer DIV_SHIFT  = ADDR_WIDTH + $clog2(PARALLEL_N - 1);
    localparam [ADDR_WIDTH-1:0] DIV_RECIP =
        ((64'd1 << DIV_SHIFT) + PARALLEL_N - 1) / PARALLEL_N;

    wire [ADDR_WIDTH-1:0] addr = wr_enable ? wr_addr : rd_addr;
    wire [ADDR_WIDTH-1:0] quotient;
    reg [ADDR_WIDTH-1:0] addr_s1;
    reg [ADDR_WIDTH-1:0] index_s2;
    reg [BANK_BITS-1:0] bank_s2, bank_s3;
    reg write_s1, write_s2, write_in_range_s1, write_in_range_s2;
    reg parallel_s1, parallel_s2, parallel_s3;
    reg [BITWIDTH-1:0] data_s1, data_s2;
    wire [BITWIDTH-1:0] bank_data [0:PARALLEL_N-1];

    // The rounded-up reciprocal gives the exact quotient across the address
    // range. Register that product before decoding the bank and RAM address.
    if (PARALLEL_N == 1) begin : gen_no_divide
        assign quotient = addr_s1;
    end else begin : gen_divide
        reg [2*ADDR_WIDTH-1:0] product;
        always @(posedge clk)
            product <= addr * DIV_RECIP;
        assign quotient = product >> DIV_SHIFT;
    end

    always @(posedge clk) begin
        addr_s1 <= addr;
        index_s2 <= quotient;
        bank_s2 <= addr_s1[BANK_BITS-1:0] - quotient[BANK_BITS-1:0] * PARALLEL_N;
        bank_s3 <= bank_s2;
        parallel_s1 <= rd_parallel;
        parallel_s2 <= parallel_s1;
        parallel_s3 <= parallel_s2;
        data_s1 <= wr_data;
        data_s2 <= data_s1;

        if (!nrst) begin
            write_s1 <= 1'b0;
            write_s2 <= 1'b0;
        end else begin
            write_s1 <= wr_enable;
            write_s2 <= write_s1;
        end
        write_in_range_s1 <= wr_addr < CAPACITY;
        write_in_range_s2 <= write_in_range_s1;
    end

    for (genvar bank = 0; bank < PARALLEL_N; bank = bank + 1) begin : gen_bank
        localparam integer VALID_WORDS = (CAPACITY + PARALLEL_N - 1 - bank) / PARALLEL_N;
        reg [BITWIDTH-1:0] mem [0:BANK_DEPTH-1];
        reg [BITWIDTH-1:0] read_word;
        reg read_in_range_s3;
        wire next_row = bank < bank_s2;
        wire [ADDR_WIDTH-1:0] read_index = index_s2 + next_row;

        always @(posedge clk) begin
            if (nrst && write_s2 && write_in_range_s2 && bank_s2 == bank)
                mem[index_s2] <= data_s2;

            read_word <= mem[read_index];
            read_in_range_s3 <= next_row ? (index_s2 < VALID_WORDS - 1)
                                         : (index_s2 < VALID_WORDS);
        end
        assign bank_data[bank] = read_in_range_s3 ? read_word : '0;
    end

    for (genvar tap = 0; tap < PARALLEL_N; tap = tap + 1) begin : gen_lane
        wire [BANK_BITS:0] bank_offset = {1'b0, bank_s3} + tap;
        wire [BANK_BITS-1:0] lane_bank =
            (bank_offset >= PARALLEL_N) ? bank_offset - PARALLEL_N : bank_offset;
        reg [BITWIDTH-1:0] data_q;
        always @(posedge clk)
            data_q <= parallel_s3 ? bank_data[lane_bank] : (tap == 0 ? bank_data[bank_s3] : '0);
        assign rd_data[tap] = data_q;
    end
endmodule
// end Hyunkeon
