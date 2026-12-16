module top_bottleneck #(
    // bitwidth 
    parameter integer BITWIDTH                   = 16,
    parameter integer CONFIG_DATA_BITWIDTH      = 6,
    parameter integer CONFIG_BITWIDTH            = 32,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    // parallelism
    parameter integer PARALLEL_PC                = 1,
    parameter integer PARALLEL_PF                = 1,
    // Buffer address widths. Each RAM stores 2**width words.
    parameter integer BRAM_FEATRE_CAPACITY       = 14,
    parameter integer BRAM_KERNEL_CAPACITY       = 16,
    parameter integer BRAM_BIAS_CAPACITY         = 6,
// Hyunkeon (2026.12.16)
    // Maximum one-layer kernel is 3x3x64x64 words.
    parameter integer BRAM_KERNEL_WORDS          = (2**BRAM_KERNEL_CAPACITY < 36864)
                                                  ? 2**BRAM_KERNEL_CAPACITY : 36864,
/* Origin : Jihye (2026.12.14)
    parameter integer BRAM_KERNEL_WORDS          = 36864, // max one-layer kernel (3x3x64x64). 0 -> 2**capacity
*/
// end Hyunkeon
    parameter integer ADDR_BITWIDTH             = 3
)(
    input  wire                       clk,
    input  wire                       nrst,
    
    // config
    input  wire                       cfg_enable,
    input  wire [CONFIG_BITWIDTH-1:0] cfg,
    output wire [3:0]                 cfg_response,
    
    // IDMA feature
    input  wire                       dma_feature_valid,
    output wire                       dma_feature_ready,
    input  wire                       dma_feature_last,
    input  wire [BITWIDTH-1:0]        dma_feature_data,
    
    // IDMA kernel
    input  wire                       dma_kernel_valid,
    output wire                       dma_kernel_ready,
    input  wire                       dma_kernel_last,
    input  wire [BITWIDTH-1:0]        dma_kernel_data,

    // IDMA bias
    input  wire                       dma_bias_valid,
    output wire                       dma_bias_ready,
    input  wire                       dma_bias_last,
    input  wire [BITWIDTH-1:0]        dma_bias_data,
    
    // ODMA output
    // Hyunkeon (2026.12.16)
    output wire                       dma_result_valid,
    /* Origin : Jihye (2026.12.14)
    output reg                        dma_result_valid,
    */
    // end Hyunkeon
    input  wire                       dma_result_ready,
    output wire                       dma_result_last,
    output wire [BITWIDTH-1:0]        dma_result_data
);
// --------------------------------
// wire & reg
// --------------------------------
// Feature buffer
// Hyunkeon (2026.12.16)
localparam integer PARALLEL_N = 9;
// end Hyunkeon
wire                            fmem_wr_en   [0:1];
// Hyunkeon (2026.12.16)
// Deleted
/* Origin : Jihye (2026.12.14)
wire [BRAM_FEATRE_CAPACITY-1:0] fmem_wr_addr [0:1];
*/
// end Hyunkeon
wire [BITWIDTH-1:0]             fmem_wr_data [0:1];
// Hyunkeon (2026.12.16)
wire [BITWIDTH-1:0]             fmem_rd_data [0:1][0:PARALLEL_N-1];
wire [5:0]                      fmem_wr_width_m1;
/* Origin : Jihye (2026.12.14)
wire [BRAM_FEATRE_CAPACITY-1:0] fmem_rd_addr [0:1];
wire [BITWIDTH-1:0]             fmem_rd_data [0:1];
*/
// end Hyunkeon
// Kernel buffer
wire                            kmem_wr_en;
wire [BRAM_KERNEL_CAPACITY-1:0] kmem_wr_addr;
wire [BITWIDTH-1:0]             kmem_wr_data;
wire [BRAM_KERNEL_CAPACITY-1:0] kmem_rd_addr;
// Hyunkeon (2026.12.16)
wire                            kmem_rd_parallel;
wire [BITWIDTH-1:0]             kmem_rd_data [0:PARALLEL_N-1];
/* Origin : Jihye (2026.12.14)
wire [BITWIDTH-1:0]             kmem_rd_data;
*/
// end Hyunkeon
// Bias buffer
wire                          bmem_wr_en;
wire [BRAM_BIAS_CAPACITY-1:0] bmem_wr_addr;
wire [BITWIDTH-1:0]           bmem_wr_data;
wire [BRAM_BIAS_CAPACITY-1:0] bmem_rd_addr;
wire [BITWIDTH-1:0]           bmem_rd_data;
// Residual buffer holds a feature map.
wire                            rmem_wr_en;
wire [BRAM_FEATRE_CAPACITY-1:0] rmem_wr_addr;
wire [BITWIDTH-1:0]             rmem_wr_data;
wire [BRAM_FEATRE_CAPACITY-1:0] rmem_rd_addr;
wire [BITWIDTH-1:0]             rmem_rd_data;

// core
wire                                  mac_enable;
wire [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration;
wire                                  residual_enable;
wire                                  relu_enable;
wire                                  pooling_enable;
wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration;
wire                                  gap_enable;
wire [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration;
// Hyunkeon (2026.12.16)
wire                                  controller_in_enable;
wire [BITWIDTH-1:0]                   in_data [0:PARALLEL_N-1];
/* Origin : Jihye (2026.12.14)
wire                                  in_enable;
wire [BITWIDTH-1:0]                   in_data;
*/
// end Hyunkeon
wire                                  out_enable;
wire [BITWIDTH-1:0]                   out_data;

// buffer switch
wire is_fmem0_in;
wire is_feature_in;
// Hyunkeon (2026.12.16)
// Feature-memory requests and AXI output pipeline.
wire fmem_read_issue, fmem_read_first, fmem_write_first;
wire fmem_output_mode;
wire fmem_read_valid [0:1];
wire signed [9:0] pll_ix, pll_iy;
wire pll_fmem_window;
wire [5:0] pll_fmem_channel;
wire fmem_read_bank = fmem_output_mode ? is_fmem0_in : ~is_fmem0_in;
localparam integer RESULT_FIFO_DEPTH = 16;
localparam integer RESULT_PTR_W = $clog2(RESULT_FIFO_DEPTH);
reg [BITWIDTH-1:0] result_fifo [0:RESULT_FIFO_DEPTH-1];
reg [RESULT_PTR_W:0] result_write_ptr, result_read_ptr;
wire result_empty = result_write_ptr == result_read_ptr;
wire push_result = fmem_output_mode && fmem_read_valid[is_fmem0_in];
/* Origin : Jihye (2026.12.14)
wire is_zero;
wire is_skip_connection;
// dma output
reg [BITWIDTH-1:0] dma_result_data_buf;
wire [BITWIDTH-1:0] dma_result_data_temp;
wire output_init_flag;

always @(posedge clk or negedge nrst) begin
    if (!nrst) begin
        dma_result_data_buf <= 0;
    end else if ((dma_result_valid & dma_result_ready) | output_init_flag) begin
        dma_result_data_buf <= dma_result_data_temp;
    end else begin
        dma_result_data_buf <= dma_result_data_buf;
    end
end

*/
// end Hyunkeon

// --------------------------------
// controll
// --------------------------------
// ping-pong datapath 
// Hyunkeon (2026.12.16)
// Deleted
/* Origin : Jihye (2026.12.14)
assign in_data          = (is_zero) ? '0 : fmem_rd_data[~is_fmem0_in];
assign fmem_wr_data[0]  = (is_feature_in) ? dma_feature_data : out_data;
assign fmem_wr_data[1]  = (is_feature_in) ? dma_feature_data : out_data;
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
for (genvar tap = 0; tap < PARALLEL_N; tap = tap + 1) begin : gen_core_input
    reg [BITWIDTH-1:0] feature_q;
    always @(posedge clk)
        feature_q <= fmem_rd_data[~is_fmem0_in][tap];
    assign in_data[tap] = feature_q;
end
assign fmem_wr_data[0] = is_feature_in ? dma_feature_data : out_data;
assign fmem_wr_data[1] = is_feature_in ? dma_feature_data : out_data;
assign dma_result_data = result_fifo[result_read_ptr[RESULT_PTR_W-1:0]];
assign kmem_wr_data = dma_kernel_data;
assign bmem_wr_data = dma_bias_data;
assign rmem_wr_data = out_data;
/* Origin : Jihye (2026.12.14)
// DMA datapath
assign dma_result_data = dma_result_data_buf;
assign dma_result_data_temp  = fmem_rd_data[is_fmem0_in];
assign kmem_wr_data     = dma_kernel_data;
assign bmem_wr_data     = dma_bias_data;
assign rmem_wr_data     = out_data;
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
always @(posedge clk) begin
    if (!nrst || !fmem_output_mode) begin
        result_write_ptr <= '0;
        result_read_ptr <= '0;
    end else begin
        if (push_result) begin
            result_fifo[result_write_ptr[RESULT_PTR_W-1:0]] <= fmem_rd_data[is_fmem0_in][0];
            result_write_ptr <= result_write_ptr + 1'b1;
        end
        if (dma_result_valid && dma_result_ready)
            result_read_ptr <= result_read_ptr + 1'b1;
    end
end

for (genvar bank = 0; bank < 2; bank = bank + 1) begin : gen_feature_mem
    reg [5:0] bank_width_m1;
    wire read_this_bank = fmem_read_issue && (fmem_read_bank == bank);
    wire [BITWIDTH-1:0] bank_data [0:PARALLEL_N-1];
/* Origin : Jihye (2026.12.14)
// --------------------------------
// Buffer
// --------------------------------
// Feature buffer
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
    always @(posedge clk) begin
        if (!nrst)
            bank_width_m1 <= '0;
        else if (fmem_wr_en[bank])
            bank_width_m1 <= fmem_wr_width_m1;
/* Origin : Jihye (2026.12.14)
generate
    for (genvar i = 0; i < 2; i = i + 1) begin : gen_feature_mem
        buffer #(
            .DEPTH    (BRAM_FEATRE_CAPACITY),
            .BITWIDTH (BITWIDTH)
        ) u_mem (
            .clka  (clk),
            .wea   (fmem_wr_en[i]),
            .addra (fmem_wr_addr[i]),
            .dina  (fmem_wr_data[i]),
            .clkb  (clk),
            .addrb (fmem_rd_addr[i]),
            .doutb (fmem_rd_data[i])
        );
*/
// end Hyunkeon
    end
// Hyunkeon (2026.12.16)
// Deleted
/* Origin : Jihye (2026.12.14)
endgenerate
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
    for (genvar tap = 0; tap < PARALLEL_N; tap = tap + 1) begin : gen_bank_data
        assign fmem_rd_data[bank][tap] = bank_data[tap];
    end
/* Origin : Jihye (2026.12.14)
// Kernel buffer
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
    banks_fmem #(
        .BITWIDTH   (BITWIDTH),
        .ADDR_WIDTH (BRAM_FEATRE_CAPACITY),
        .PARALLEL_N (PARALLEL_N)
    ) u_mem (
        .clk         (clk),
        .nrst        (nrst),
        .wr_enable   (fmem_wr_en[bank]),
        .wr_first    (fmem_write_first),
        .wr_data     (fmem_wr_data[bank]),
        .wr_width_m1 (fmem_wr_width_m1),
        .rd_enable   (read_this_bank),
        .rd_first    (fmem_read_first),
        .rd_window   (pll_fmem_window),
        .rd_channel  (pll_fmem_channel),
        .rd_x        (pll_ix),
        .rd_y        (pll_iy),
        .rd_width_m1 (bank_width_m1),
        .rd_valid    (fmem_read_valid[bank]),
        .rd_data     (bank_data)
    );
end

banks_kmem #(
    .BITWIDTH   (BITWIDTH),
    .ADDR_WIDTH (BRAM_KERNEL_CAPACITY),
    .WORDS      (BRAM_KERNEL_WORDS),
    .PARALLEL_N (PARALLEL_N)
/* Origin : Jihye (2026.12.14)
buffer #(
    .DEPTH    (BRAM_KERNEL_CAPACITY),
    .BITWIDTH (BITWIDTH),
    .WORDS    (BRAM_KERNEL_WORDS)
*/
// end Hyunkeon
) u_kernel_mem (
// Hyunkeon (2026.12.16)
    .clk         (clk),
    .nrst        (nrst),
    .wr_enable   (kmem_wr_en),
    .wr_addr     (kmem_wr_addr),
    .wr_data     (kmem_wr_data),
    .rd_parallel (kmem_rd_parallel),
    .rd_addr     (kmem_rd_addr),
    .rd_data     (kmem_rd_data)
/* Origin : Jihye (2026.12.14)
    .clka  (clk),
    .wea   (kmem_wr_en),
    .addra (kmem_wr_addr),
    .dina  (kmem_wr_data),
    .clkb  (clk),
    .addrb (kmem_rd_addr),
    .doutb (kmem_rd_data)
*/
// end Hyunkeon
);

// Hyunkeon (2026.12.16)
// Deleted
/* Origin : Jihye (2026.12.14)
// Bias buffer

*/
// end Hyunkeon
buffer #(
    .DEPTH    (BRAM_BIAS_CAPACITY),
    .BITWIDTH (BITWIDTH)
) u_bias_mem (
    .clka  (clk),
    .wea   (bmem_wr_en),
    .addra (bmem_wr_addr),
    .dina  (bmem_wr_data),
    .clkb  (clk),
    .addrb (bmem_rd_addr),
    .doutb (bmem_rd_data)
);

// Hyunkeon (2026.12.16)
// Deleted
/* Origin : Jihye (2026.12.14)
// Residual buffer holds a feature map.

*/
// end Hyunkeon
buffer #(
    .DEPTH    (BRAM_FEATRE_CAPACITY),
    .BITWIDTH (BITWIDTH)
) u_residual_mem (
    .clka  (clk),
    .wea   (rmem_wr_en),
    .addra (rmem_wr_addr),
    .dina  (rmem_wr_data),
    .clkb  (clk),
    .addrb (rmem_rd_addr),
    .doutb (rmem_rd_data)
);

// Hyunkeon (2026.12.16)
// Deleted
/* Origin : Jihye (2026.12.14)
// --------------------------------
// Controller
// --------------------------------

*/
// end Hyunkeon
controller #(
    .CONFIG_BITWIDTH            (CONFIG_BITWIDTH),
    .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
    .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
    .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
    .BRAM_FEATRE_CAPACITY       (BRAM_FEATRE_CAPACITY),
    .BRAM_KERNEL_CAPACITY       (BRAM_KERNEL_CAPACITY),
// Hyunkeon (2026.12.16)
    .BRAM_BIAS_CAPACITY         (BRAM_BIAS_CAPACITY),
    .CONFIG_DATA_BITWIDTH       (CONFIG_DATA_BITWIDTH),
    .ADDR_BITWIDTH              (ADDR_BITWIDTH),
    .RESULT_FIFO_DEPTH         (RESULT_FIFO_DEPTH)
/* Origin : Jihye (2026.12.14)
    .BRAM_BIAS_CAPACITY          (BRAM_BIAS_CAPACITY),
    .CONFIG_DATA_BITWIDTH        (CONFIG_DATA_BITWIDTH),
    .ADDR_BITWIDTH               (ADDR_BITWIDTH)
*/
// end Hyunkeon
) u_controller (
// Hyunkeon (2026.12.16)
    .clk                (clk),
    .nrst               (nrst),
    .cfg_enable         (cfg_enable),
    .cfg                (cfg),
    .cfg_response       (cfg_response),
    .mac_enable         (mac_enable),
    .mac_iteration      (mac_iteration),
    .residual_enable    (residual_enable),
    .relu_enable        (relu_enable),
    .pooling_enable     (pooling_enable),
    .pooling_iteration  (pooling_iteration),
    .gap_enable         (gap_enable),
    .gap_iteration      (gap_iteration),
    .is_fmem0_in        (is_fmem0_in),
    .is_feature_in      (is_feature_in),
    .fmem_read_issue    (fmem_read_issue),
    .fmem_read_first    (fmem_read_first),
    .fmem_output_mode   (fmem_output_mode),
    .fmem_output_valid  (!result_empty),
    .in_enable          (controller_in_enable),
    .out_enable         (out_enable),
    .is_zero            (),
    .is_skip_connection (),
    .dma_feature_valid  (dma_feature_valid),
    .dma_feature_ready  (dma_feature_ready),
    .dma_feature_last   (dma_feature_last),
    .dma_kernel_valid   (dma_kernel_valid),
    .dma_kernel_ready   (dma_kernel_ready),
    .dma_kernel_last    (dma_kernel_last),
    .dma_bias_valid     (dma_bias_valid),
    .dma_bias_ready     (dma_bias_ready),
    .dma_bias_last      (dma_bias_last),
    .dma_result_valid   (dma_result_valid),
    .dma_result_ready   (dma_result_ready),
    .dma_result_last    (dma_result_last),
    .fmem_wr_enable     (fmem_wr_en),
    .fmem_write_first   (fmem_write_first),
    .kmem_wr_enable     (kmem_wr_en),
    .kmem_wr_addr       (kmem_wr_addr),
    .kmem_rd_addr       (kmem_rd_addr),
    .bmem_wr_enable     (bmem_wr_en),
    .bmem_wr_addr       (bmem_wr_addr),
    .bmem_rd_addr       (bmem_rd_addr),
    .rmem_wr_enable     (rmem_wr_en),
    .rmem_wr_addr       (rmem_wr_addr),
    .rmem_rd_addr       (rmem_rd_addr),
    .pll_ix             (pll_ix),
    .pll_iy             (pll_iy),
    .pll_i_size         (),
    .pll_fmem_window    (pll_fmem_window),
    .pll_fmem_channel   (pll_fmem_channel),
    .fmem_wr_width_m1   (fmem_wr_width_m1),
    .kmem_rd_parallel   (kmem_rd_parallel)
/* Origin : Jihye (2026.12.14)
    .clk               (clk),
    .nrst              (nrst),
    // config
    .cfg_enable        (cfg_enable),
    .cfg               (cfg),
    .cfg_response      (cfg_response),
    .mac_enable        (mac_enable),
    .mac_iteration     (mac_iteration),
    .residual_enable   (residual_enable),
    .relu_enable       (relu_enable),
    .pooling_enable    (pooling_enable),
    .pooling_iteration (pooling_iteration),
    .gap_enable        (gap_enable),
    .gap_iteration     (gap_iteration),
    // control
    .is_fmem0_in       (is_fmem0_in),
    .is_feature_in     (is_feature_in),
    .output_init_flag  (output_init_flag),
    // I/O
    .in_enable         (in_enable),
    .out_enable        (out_enable),
    .is_zero           (is_zero),
    .is_skip_connection (is_skip_connection),
    // DMAs
    .dma_feature_valid (dma_feature_valid),
    .dma_feature_ready (dma_feature_ready),
    .dma_feature_last  (dma_feature_last),
    .dma_kernel_valid  (dma_kernel_valid),
    .dma_kernel_ready  (dma_kernel_ready),
    .dma_kernel_last   (dma_kernel_last),
    .dma_bias_valid    (dma_bias_valid),
    .dma_bias_ready    (dma_bias_ready),
    .dma_bias_last     (dma_bias_last),
    .dma_result_valid  (dma_result_valid),
    .dma_result_ready  (dma_result_ready),
    .dma_result_last   (dma_result_last),
    // mem control
    .fmem_wr_enable    (fmem_wr_en),
    .fmem_wr_addr      (fmem_wr_addr),
    .fmem_rd_addr      (fmem_rd_addr),
    .kmem_wr_enable    (kmem_wr_en),
    .kmem_wr_addr      (kmem_wr_addr),
    .kmem_rd_addr      (kmem_rd_addr),
    .bmem_wr_enable    (bmem_wr_en),
    .bmem_wr_addr      (bmem_wr_addr),
    .bmem_rd_addr      (bmem_rd_addr),
    .rmem_wr_enable    (rmem_wr_en),
    .rmem_wr_addr      (rmem_wr_addr),
    .rmem_rd_addr      (rmem_rd_addr)

*/
// end Hyunkeon
);

// Hyunkeon (2026.12.16)
// Match the feature-memory and ping-pong selection stages at the core input.
localparam integer ALIGN_STAGES = 5;
reg [ALIGN_STAGES-1:0] aligned_valid;
reg [BITWIDTH-1:0] bias_pipe [0:ALIGN_STAGES-1];
reg [BITWIDTH-1:0] residual_pipe [0:ALIGN_STAGES-1];
wire [BITWIDTH-1:0] aligned_kernel [0:PARALLEL_N-1];

always @(posedge clk) begin
    if (!nrst)
        aligned_valid <= '0;
    else
        aligned_valid <= {aligned_valid[ALIGN_STAGES-2:0], controller_in_enable};

    bias_pipe[0] <= bmem_rd_data;
    residual_pipe[0] <= rmem_rd_data;
    for (integer stage = 1; stage < ALIGN_STAGES; stage = stage + 1) begin
        bias_pipe[stage] <= bias_pipe[stage-1];
        residual_pipe[stage] <= residual_pipe[stage-1];
    end
end

for (genvar tap = 0; tap < PARALLEL_N; tap = tap + 1) begin : gen_kernel_alignment
    reg [BITWIDTH-1:0] data_q, data_q2;
    always @(posedge clk) begin
        data_q <= kmem_rd_data[tap];
        data_q2 <= data_q;
    end
    assign aligned_kernel[tap] = data_q2;
end

/* Origin : Jihye (2026.12.14)
// --------------------------------
// Core
// --------------------------------
*/
// end Hyunkeon
core #(
    .BITWIDTH                   (BITWIDTH),
    .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
    .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
    .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
    .PARALLEL_PC                (PARALLEL_PC),
// Hyunkeon (2026.12.16)
    .PARALLEL_PF                (PARALLEL_PF),
    .PARALLEL_N                 (PARALLEL_N)
/* Origin : Jihye (2026.12.14)
    .PARALLEL_PF                (PARALLEL_PF)
*/
// end Hyunkeon
) u_core (
    .clk               (clk),
    .nrst              (nrst),
    // control
    .mac_enable        (mac_enable),        // mac 
    .mac_iteration     (mac_iteration),
    .residual_enable   (residual_enable),   // residual
    .relu_enable       (relu_enable),       // relu
    .pooling_enable    (pooling_enable),    // pooling
    .pooling_iteration (pooling_iteration), 
    .gap_enable        (gap_enable),        // GAP
    .gap_iteration     (gap_iteration),
    // input
    // Hyunkeon (2026.12.16)
    .in_enable         (aligned_valid[ALIGN_STAGES-1]),
    /* Origin : Jihye (2026.12.14)
    .in_enable         (in_enable),
    */
    // end Hyunkeon
    .in_data           (in_data),
// Hyunkeon (2026.12.16)
    .kernel_data       (aligned_kernel),
    .bias_data         (bias_pipe[ALIGN_STAGES-1]),
    .residual_data     (residual_pipe[ALIGN_STAGES-1]),
/* Origin : Jihye (2026.12.14)
    .kernel_data       (kmem_rd_data),
    .bias_data         (bmem_rd_data),
    .residual_data     (rmem_rd_data),
*/
// end Hyunkeon
    // output
    .out_enable        (out_enable),        
    .out_data          (out_data)
);

endmodule
