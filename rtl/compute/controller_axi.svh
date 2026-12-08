// ----------------------------------------------------------------------------
// DMA input handshake
// ----------------------------------------------------------------------------
assign dma_feature_ready = (cstate == IN_FEATURE);
assign dma_kernel_ready  = (cstate == IN_KERNEL);
assign dma_bias_ready    = (cstate == IN_BIAS);

assign dma_feature_hk = dma_feature_valid & dma_feature_ready;
assign dma_kernel_hk  = dma_kernel_valid  & dma_kernel_ready;
assign dma_bias_hk    = dma_bias_valid    & dma_bias_ready;

// ----------------------------------------------------------------------------
// Result stream  (2-clock warm-up)
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : OUTPUT_WARMUP
    if (!nrst)                  out_warm <= 2'd0;
    else if (cstate != OUTPUT)  out_warm <= 2'd0;
    else if (out_warm != 2'd2)  out_warm <= out_warm + 2'd1;
end

assign output_init_flag = (cstate == OUTPUT) & (out_warm == 2'd1);
assign dma_result_valid = (cstate == OUTPUT) & (out_warm == 2'd2);
assign dma_result_hk    = dma_result_valid & dma_result_ready;
assign dma_result_last  = dma_result_valid & (cnt_dma_output == len_output);

// ----------------------------------------------------------------------------
// Next read address
// ----------------------------------------------------------------------------
logic [BITWIDTH_CNT-1:0] out_next;
assign out_next    = cnt_dma_output + 1 + {{(BITWIDTH_CNT-1){1'b0}}, dma_result_hk};
assign out_rd_addr = (out_warm == 2'd0) ? '0 : out_next[BRAM_FEATRE_CAPACITY-1:0];
