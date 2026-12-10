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
    output reg                        dma_result_valid,
    input  wire                       dma_result_ready,
    output wire                       dma_result_last,
    output wire [BITWIDTH-1:0]        dma_result_data
);
// [SECTION 1] Kernel Buffer storage size
// Keep the external address width unchanged
// Allocate 36864 words only for the 16-bit ResNet-20 Kernel Buffer
// Smaller test configurations retain their original full capacity
localparam integer KERNEL_STORAGE_WORDS =
    (BITWIDTH == 16 && BRAM_KERNEL_CAPACITY == 16) ?
    (3 * 3 * 64 * 64) : (1 << BRAM_KERNEL_CAPACITY);

// --------------------------------
// wire & reg
// --------------------------------
// Feature buffer
wire                            fmem_wr_en   [0:1];
wire [BRAM_FEATRE_CAPACITY-1:0] fmem_wr_addr [0:1];
wire [BITWIDTH-1:0]             fmem_wr_data [0:1];
wire [BRAM_FEATRE_CAPACITY-1:0] fmem_rd_addr [0:1];
wire [BITWIDTH-1:0]             fmem_rd_data [0:1];
// Kernel buffer
wire                            kmem_wr_en;
wire [BRAM_KERNEL_CAPACITY-1:0] kmem_wr_addr;
wire [BITWIDTH-1:0]             kmem_wr_data;
wire [BRAM_KERNEL_CAPACITY-1:0] kmem_rd_addr;
wire [BITWIDTH-1:0]             kmem_rd_data;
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
wire                                  in_enable;
wire [BITWIDTH-1:0]                   in_data;
wire                                  out_enable;
wire [BITWIDTH-1:0]                   out_data;

// buffer switch
wire is_fmem0_in;
wire is_feature_in;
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


// --------------------------------
// controll
// --------------------------------
// ping-pong datapath 
assign in_data          = (is_zero) ? '0 : fmem_rd_data[~is_fmem0_in]; 
assign fmem_wr_data[0]  = (is_feature_in) ? dma_feature_data : out_data;
assign fmem_wr_data[1]  = (is_feature_in) ? dma_feature_data : out_data;

// DMA datapath
assign dma_result_data = dma_result_data_buf; 
assign dma_result_data_temp  = fmem_rd_data[is_fmem0_in];
assign kmem_wr_data     = dma_kernel_data;
assign bmem_wr_data     = dma_bias_data;
assign rmem_wr_data     = out_data;

// --------------------------------
// Buffer
// --------------------------------
// Feature buffer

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
    end
endgenerate

// Kernel buffer

buffer #(
    .DEPTH      (BRAM_KERNEL_CAPACITY),
    .BITWIDTH   (BITWIDTH),
    .WORD_COUNT (KERNEL_STORAGE_WORDS)
) u_kernel_mem (
    .clka  (clk),
    .wea   (kmem_wr_en),
    .addra (kmem_wr_addr),
    .dina  (kmem_wr_data),
    .clkb  (clk),
    .addrb (kmem_rd_addr),
    .doutb (kmem_rd_data)
);

// Bias buffer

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

// Residual buffer holds a feature map.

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

// --------------------------------
// Controller
// --------------------------------

controller #(
    .CONFIG_BITWIDTH            (CONFIG_BITWIDTH),
    .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
    .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
    .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
    .BRAM_FEATRE_CAPACITY       (BRAM_FEATRE_CAPACITY),
    .BRAM_KERNEL_CAPACITY       (BRAM_KERNEL_CAPACITY),
    .KERNEL_STORAGE_WORDS       (KERNEL_STORAGE_WORDS),
    .BRAM_BIAS_CAPACITY          (BRAM_BIAS_CAPACITY),
    .CONFIG_DATA_BITWIDTH        (CONFIG_DATA_BITWIDTH),
    .ADDR_BITWIDTH               (ADDR_BITWIDTH)
) u_controller (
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

);

// --------------------------------
// Core
// --------------------------------
core #(
    .BITWIDTH                   (BITWIDTH),
    .BITWIDTH_MAC_ITERATION     (BITWIDTH_MAC_ITERATION),
    .BITWIDTH_POOLING_ITERATION (BITWIDTH_POOLING_ITERATION),
    .BITWIDTH_GAP_ITERATION     (BITWIDTH_GAP_ITERATION),
    .PARALLEL_PC                (PARALLEL_PC),
    .PARALLEL_PF                (PARALLEL_PF)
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
    .in_enable         (in_enable),         
    .in_data           (in_data),
    .kernel_data       (kmem_rd_data),                  
    .bias_data         (bmem_rd_data),
    .residual_data     (rmem_rd_data),
    // output
    .out_enable        (out_enable),        
    .out_data          (out_data)
);

endmodule
