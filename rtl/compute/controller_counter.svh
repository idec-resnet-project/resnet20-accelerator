// ----------------------------------------------------------------------------
// Counters  (+1 per transfer, 0 outside the state)
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : COUNT_FEATURE
    if (!nrst)                       cnt_feature <= '0;
    else if (cstate != IN_FEATURE)   cnt_feature <= '0;
    else if (dma_feature_hk)         cnt_feature <= cnt_feature + 1;
end

always_ff @(posedge clk or negedge nrst) begin : COUNT_KERNEL
    if (!nrst)                       cnt_kernel <= '0;
    else if (cstate != IN_KERNEL)    cnt_kernel <= '0;
    else if (dma_kernel_hk)          cnt_kernel <= cnt_kernel + 1;
end

always_ff @(posedge clk or negedge nrst) begin : COUNT_BIAS
    if (!nrst)                       cnt_bias <= '0;
    else if (cstate != IN_BIAS)      cnt_bias <= '0;
    else if (dma_bias_hk)            cnt_bias <= cnt_bias + 1;
end

always_ff @(posedge clk or negedge nrst) begin : COUNT_CORE_OUT
    if (!nrst)                       cnt_output <= '0;
    else if (cstate != RUN)          cnt_output <= '0;
    else if (out_enable)             cnt_output <= cnt_output + 1;
end

always_ff @(posedge clk or negedge nrst) begin : COUNT_DMA_OUT
    if (!nrst)                       cnt_dma_output <= '0;
    else if (cstate != OUTPUT)       cnt_dma_output <= '0;
    else if (dma_result_hk)          cnt_dma_output <= cnt_dma_output + 1;
end
