// Hyunkeon (2026.12.16)
module banks_fmem #(
    parameter integer BITWIDTH     = 16,
    parameter integer ADDR_WIDTH   = 14,
    parameter integer COORD_WIDTH  = 10,
    parameter integer SIZE_WIDTH   = 6,
    parameter integer PARALLEL_N   = 9
)(
    input  wire                          clk,
    input  wire                          nrst,
    input  wire                          wr_enable,
    input  wire                          wr_first,
    input  wire [BITWIDTH-1:0]           wr_data,
    input  wire [SIZE_WIDTH-1:0]         wr_width_m1,
    input  wire                          rd_enable,
    input  wire                          rd_first,
    input  wire                          rd_window,
    input  wire [SIZE_WIDTH-1:0]         rd_channel,
    input  wire signed [COORD_WIDTH-1:0] rd_x,
    input  wire signed [COORD_WIDTH-1:0] rd_y,
    input  wire [SIZE_WIDTH-1:0]         rd_width_m1,
    output wire                          rd_valid,
    output wire [BITWIDTH-1:0]           rd_data [0:PARALLEL_N-1]
);

    localparam integer BANKS = 9;
    localparam integer CAPACITY = 1 << ADDR_WIDTH;

    function integer bank_depth;
        integer width;
        integer channels;
        integer tiles;
        integer words;
        begin
            bank_depth = 1;
            for (width = 1; width <= (1 << SIZE_WIDTH); width = width + 1) begin
                channels = (CAPACITY + width*width - 1) / (width*width);
                if (channels > (1 << SIZE_WIDTH))
                    channels = 1 << SIZE_WIDTH;
                tiles = (width + 2) / 3;
                words = channels * tiles * tiles;
                if (words > bank_depth)
                    bank_depth = words;
            end
        end
    endfunction

    localparam integer DEPTH = bank_depth();
    localparam integer INDEX_W = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam integer TILE_W = SIZE_WIDTH - 1;

    // Sequential DMA and linear RUN accesses track coordinates as requests are
    // accepted. A window already has coordinates and a channel from the scheduler.
    reg [SIZE_WIDTH-1:0] write_x, write_y, write_channel;
    reg [SIZE_WIDTH-1:0] read_x, read_y, read_channel;
    wire request_first = wr_enable ? wr_first : rd_first;
    wire use_window = !wr_enable && rd_window;
    wire [SIZE_WIDTH-1:0] width_m1 = wr_enable ? wr_width_m1 : rd_width_m1;
    wire [SIZE_WIDTH-1:0] linear_x = request_first ? '0 : (wr_enable ? write_x : read_x);
    wire [SIZE_WIDTH-1:0] linear_y = request_first ? '0 : (wr_enable ? write_y : read_y);
    wire [SIZE_WIDTH-1:0] linear_channel =
        request_first ? '0 : (wr_enable ? write_channel : read_channel);
    wire end_x = linear_x == width_m1;
    wire end_y = linear_y == width_m1;
    wire [SIZE_WIDTH-1:0] next_x = end_x ? '0 : linear_x + 1'b1;
    wire [SIZE_WIDTH-1:0] next_y = end_x ? (end_y ? '0 : linear_y + 1'b1) : linear_y;
    wire [SIZE_WIDTH-1:0] next_channel = linear_channel + (end_x && end_y);

    reg [6:0] read_valid;
    reg [4:0] write_valid;
    reg [BITWIDTH-1:0] write_data_pipe [0:4];
    reg [SIZE_WIDTH-1:0] width_q, channel_q, channel_s1, channel_s2;
    reg [TILE_W-1:0] tile_pitch_s1;
    reg [2*TILE_W-1:0] plane_pitch_s2;
    reg [INDEX_W-1:0] channel_base_s3;
    wire [SIZE_WIDTH+1:0] rounded_width = {2'b0, width_q} + 3;
    assign rd_valid = read_valid[6];

    always @(posedge clk) begin
        if (!nrst) begin
            {write_channel, write_y, write_x} <= '0;
            {read_channel, read_y, read_x} <= '0;
            read_valid <= '0;
            write_valid <= '0;
        end else begin
            if (wr_enable)
                {write_channel, write_y, write_x} <= {next_channel, next_y, next_x};
            else if (rd_enable && !rd_window)
                {read_channel, read_y, read_x} <= {next_channel, next_y, next_x};
            read_valid <= {read_valid[5:0], rd_enable && !wr_enable};
            write_valid <= {write_valid[3:0], wr_enable};
        end
    end

    always @(posedge clk) begin
        width_q <= width_m1;
        channel_q <= use_window ? rd_channel : linear_channel;
        channel_s1 <= channel_q;
        channel_s2 <= channel_s1;
        tile_pitch_s1 <= rounded_width / 3;
        plane_pitch_s2 <= tile_pitch_s1 * tile_pitch_s1;
        channel_base_s3 <= channel_s2 * plane_pitch_s2;
        write_data_pipe[0] <= wr_data;
        for (integer stage = 1; stage < 5; stage = stage + 1)
            write_data_pipe[stage] <= write_data_pipe[stage-1];
    end

    wire [BITWIDTH-1:0] bank_data [0:BANKS-1];
    wire [3:0] lane_bank [0:PARALLEL_N-1];
    wire [INDEX_W-1:0] lane_offset [0:PARALLEL_N-1];
    wire lane_valid [0:PARALLEL_N-1];

    for (genvar lane = 0; lane < PARALLEL_N; lane = lane + 1) begin : gen_lane
        localparam signed [COORD_WIDTH:0] DX = lane % 3;
        localparam signed [COORD_WIDTH:0] DY = lane / 3;
        wire signed [COORD_WIDTH:0] x = use_window ? rd_x + DX : $signed({1'b0, linear_x});
        wire signed [COORD_WIDTH:0] y = use_window ? rd_y + DY : $signed({1'b0, linear_y});
        reg [SIZE_WIDTH-1:0] x_q, y_q;
        reg valid_q, valid_s1, valid_s2, valid_s3, valid_s4, valid_s5;
        reg [3:0] bank_s1, bank_s2, bank_s3, bank_s4, bank_s5;
        reg [TILE_W-1:0] x_tile_s1, y_tile_s1, x_tile_s2;
        reg [2*TILE_W-1:0] row_offset_s2;
        reg [INDEX_W-1:0] offset_s3;
        reg [BITWIDTH-1:0] data_q;

        always @(posedge clk) begin
            x_q <= x[SIZE_WIDTH-1:0];
            y_q <= y[SIZE_WIDTH-1:0];
            valid_q <= use_window ? (x >= 0 && y >= 0 && x <= $signed({1'b0, width_m1})
                                                            && y <= $signed({1'b0, width_m1}))
                                  : (lane == 0);
            valid_s1 <= valid_q;
            valid_s2 <= valid_s1;
            valid_s3 <= valid_s2;
            valid_s4 <= valid_s3;
            valid_s5 <= valid_s4;
            bank_s1 <= (y_q % 3) * 3 + x_q % 3;
            bank_s2 <= bank_s1;
            bank_s3 <= bank_s2;
            bank_s4 <= bank_s3;
            bank_s5 <= bank_s4;
            x_tile_s1 <= x_q / 3;
            y_tile_s1 <= y_q / 3;
            x_tile_s2 <= x_tile_s1;
            row_offset_s2 <= y_tile_s1 * tile_pitch_s1;
            offset_s3 <= row_offset_s2 + x_tile_s2;
            data_q <= valid_s5 ? bank_data[bank_s5] : '0;
        end

        assign lane_bank[lane] = bank_s3;
        assign lane_offset[lane] = offset_s3;
        assign lane_valid[lane] = valid_s3;
        assign rd_data[lane] = data_q;
    end

    for (genvar bank = 0; bank < BANKS; bank = bank + 1) begin : gen_bank
        reg [BITWIDTH-1:0] mem [0:DEPTH-1];
        reg [BITWIDTH-1:0] read_word;
        reg [INDEX_W-1:0] offset, address_q;
        reg selected, selected_q;

        // At most one lane of a 3x3 window touches this bank.
        always @* begin
            offset = '0;
            selected = 1'b0;
            for (integer tap = 0; tap < PARALLEL_N; tap = tap + 1) begin
                if (lane_valid[tap] && lane_bank[tap] == bank) begin
                    offset = offset | lane_offset[tap];
                    selected = 1'b1;
                end
            end
        end

        always @(posedge clk) begin
            address_q <= channel_base_s3 + offset;
            selected_q <= selected;
            if (nrst && selected_q) begin
                if (write_valid[4])
                    mem[address_q] <= write_data_pipe[4];
                else if (read_valid[4])
                    read_word <= mem[address_q];
            end
        end

        assign bank_data[bank] = read_word;
    end
endmodule
// end Hyunkeon
