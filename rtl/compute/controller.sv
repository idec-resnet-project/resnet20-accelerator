module controller #(
    parameter integer CONFIG_BITWIDTH            = 32,
    parameter integer CONFIG_DATA_BITWIDTH       = 6,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    parameter integer BRAM_FEATRE_CAPACITY       = 14,   
    parameter integer BRAM_KERNEL_CAPACITY       = 16,   
    parameter integer BRAM_BIAS_CAPACITY         = 6,    
    parameter integer ADDR_BITWIDTH              = 3     
)(
    input  wire                                   clk,
    input  wire                                   nrst,

    // config (AXI-Lite register)
    input  wire                                   cfg_enable,     
    input  wire [CONFIG_BITWIDTH-1:0]             cfg,             
    output logic [3:0]                            cfg_response,    
    output logic                                  mac_enable,
    output logic [BITWIDTH_MAC_ITERATION-1:0]     mac_iteration,
    output logic                                  residual_enable,
    output logic                                  relu_enable,
    output logic                                  pooling_enable,
    output logic [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration,
    output logic                                  gap_enable,
    output logic [BITWIDTH_GAP_ITERATION-1:0]     gap_iteration,

    // core input
    output logic                                  in_enable,       
    input  wire                                   out_enable,      
    output logic                                  output_init_flag,

    // top control
    output logic                                  is_fmem0_in,     
    output logic                                  is_zero,         
    output logic                                  is_feature_in,  
    output logic                                  is_skip_connection,

    // DMA feature
    input  wire                                   dma_feature_valid,
    output logic                                  dma_feature_ready,
    input  wire                                   dma_feature_last,
    // DMA kernel
    input  wire                                   dma_kernel_valid,
    output logic                                  dma_kernel_ready,
    input  wire                                   dma_kernel_last,
    // DMA bias
    input  wire                                   dma_bias_valid,
    output logic                                  dma_bias_ready,
    input  wire                                   dma_bias_last,
    // DMA result
    output logic                                  dma_result_valid,
    input  wire                                   dma_result_ready,
    output logic                                  dma_result_last,

    // Feature buffer (Ping-Pong 2개)
    output logic                                  fmem_wr_enable [0:1],
    output logic [BRAM_FEATRE_CAPACITY-1:0]       fmem_wr_addr   [0:1],
    output logic [BRAM_FEATRE_CAPACITY-1:0]       fmem_rd_addr   [0:1],
    // Kernel buffer
    output logic                                  kmem_wr_enable,
    output logic [BRAM_KERNEL_CAPACITY-1:0]       kmem_rd_addr,
    output logic [BRAM_KERNEL_CAPACITY-1:0]       kmem_wr_addr,
    // Bias buffer
    output logic                                  bmem_wr_enable,
    output logic [BRAM_BIAS_CAPACITY-1:0]         bmem_rd_addr,
    output logic [BRAM_BIAS_CAPACITY-1:0]         bmem_wr_addr,
    // Residual buffer
    output logic                                  rmem_wr_enable,
    output logic [BRAM_FEATRE_CAPACITY-1:0]       rmem_rd_addr,
    output logic [BRAM_FEATRE_CAPACITY-1:0]       rmem_wr_addr
);

// ----------------------------------------------------------------------------
// State · Response code
// ----------------------------------------------------------------------------
typedef enum logic [7:0] {
    IDLE       = 8'b0000_0001,
    DECODE     = 8'b0000_0010,
    IN_FEATURE = 8'b0000_0100,
    IN_KERNEL  = 8'b0000_1000,
    IN_BIAS    = 8'b0001_0000,
    RUN        = 8'b0010_0000,
    OUTPUT     = 8'b0100_0000,
    ERROR      = 8'b1000_0000
} state_t;

typedef enum logic [3:0] {
    RESP_IDLE   = 4'b0000,
    RESP_DONE   = 4'b0001,   // rdata[28] = DONE
    RESP_INPUT  = 4'b0010,
    RESP_RUN    = 4'b0100,
    RESP_OUTPUT = 4'b0110,
    RESP_ERROR  = 4'b1000    // rdata[31] = ERROR
} response_t;

localparam integer CDW          = CONFIG_DATA_BITWIDTH;  
localparam integer BITWIDTH_CNT = 32;                  

// ----------------------------------------------------------------------------
// wire & reg
// ----------------------------------------------------------------------------
// ---- FSM ----
state_t                  cstate, nstate;
logic                    is_first_idle;     
logic                    cmd_done;          
logic                    feature_done, kernel_done, bias_done, run_done, result_done;
logic                    stream_error;      
logic                    decode_error;      

// ---- configure ----
logic [31:0]             inst;              
logic                    op_input, op_output, op_gap, op_pool, op_relu, op_res, op_mac, op_skip;
logic                    op_stride, op_pad;
logic [CDW-1:0]          op_w, op_c;

logic [CDW-1:0]          cur_w, cur_c;      
logic [CDW-1:0]          ctrl_fw, ctrl_fc;  
logic [CDW-1:0]          ctrl_kw;          
logic [CDW-1:0]          ctrl_ow, ctrl_oc;  
logic [CDW-1:0]          next_w;            
logic                    ctrl_stride, ctrl_padding, ctrl_skip, ctrl_input, ctrl_output;
logic [12:0]             ctrl_hw;           
logic [BITWIDTH_CNT-1:0] len_feature;       
logic [BITWIDTH_CNT-1:0] len_kernel;
logic [BITWIDTH_CNT-1:0] len_bias;
logic [BITWIDTH_CNT-1:0] len_output;

// ---- counter ----
logic [BITWIDTH_CNT-1:0] cnt_feature;       
logic [BITWIDTH_CNT-1:0] cnt_kernel;
logic [BITWIDTH_CNT-1:0] cnt_bias;
logic [BITWIDTH_CNT-1:0] cnt_output;        
logic [BITWIDTH_CNT-1:0] cnt_dma_output;    

// ---- DMA ----
logic                    dma_feature_hk, dma_kernel_hk, dma_bias_hk, dma_result_hk;
logic [1:0]              out_warm;         
logic [BRAM_FEATRE_CAPACITY-1:0] out_rd_addr;

// ----------------------------------------------------------------------------
// Sub-blocks
// ----------------------------------------------------------------------------
`include "controller_configure.svh"
`include "controller_fsm.svh"
`include "controller_counter.svh"
`include "controller_core.svh"
`include "controller_axi.svh"

endmodule
