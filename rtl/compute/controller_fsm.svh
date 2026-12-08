// ----------------------------------------------------------------------------
// Done conditions
// ----------------------------------------------------------------------------
assign feature_done = dma_feature_hk & (cnt_feature    == len_feature);
assign kernel_done  = dma_kernel_hk  & (cnt_kernel     == len_kernel);
assign bias_done    = dma_bias_hk    & (cnt_bias       == len_bias);
assign run_done     = out_enable     & (cnt_output     == len_output);
assign result_done  = dma_result_hk  & (cnt_dma_output == len_output);

// ----------------------------------------------------------------------------
// Error check  (TLAST · bad command)
// ----------------------------------------------------------------------------
assign stream_error = (dma_feature_hk & (dma_feature_last != (cnt_feature == len_feature)))
                    | (dma_kernel_hk  & (dma_kernel_last  != (cnt_kernel  == len_kernel )))
                    | (dma_bias_hk    & (dma_bias_last    != (cnt_bias    == len_bias   )));

assign decode_error = (inst[7:0] == 8'h00) | op_pool
                    | (op_input & (op_mac | op_res | op_relu | op_gap | op_skip));

// ----------------------------------------------------------------------------
// Command done
// ----------------------------------------------------------------------------
assign cmd_done = ((cstate == IN_FEATURE) & feature_done & ~stream_error)
                | ((cstate == RUN)        & run_done & ~ctrl_output)
                | ((cstate == OUTPUT)     & result_done);

// ----------------------------------------------------------------------------
// Next state
// ----------------------------------------------------------------------------
always_comb begin : FSM_NEXT
    nstate = cstate;
    case (cstate)
        IDLE:       if (cfg_enable)                 nstate = DECODE;
        DECODE: if (decode_last) begin
            if      (decode_error)                  nstate = ERROR;
            else if (op_input)                      nstate = IN_FEATURE;
            else if (op_mac)                        nstate = IN_KERNEL;
            else                                    nstate = RUN;
        end
        IN_FEATURE: if (stream_error)               nstate = ERROR;
                    else if (feature_done)          nstate = IDLE;
        IN_KERNEL:  if (stream_error)               nstate = ERROR;
                    else if (kernel_done)           nstate = IN_BIAS;
        IN_BIAS:    if (stream_error)               nstate = ERROR;
                    else if (bias_done)             nstate = RUN;
        RUN: begin
            if (run_done) begin
                if (ctrl_output)                    nstate = OUTPUT;
                else                                nstate = IDLE;
            end
        end
        OUTPUT:     if (result_done)                nstate = IDLE;
        ERROR:      if (cfg_enable)                 nstate = DECODE;
        default:                                    nstate = IDLE;
    endcase
end

// ----------------------------------------------------------------------------
// State register
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : FSM_STATE
    if (!nrst) cstate <= IDLE;
    else       cstate <= nstate;
end

// ----------------------------------------------------------------------------
// Response code
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : FIRST_IDLE
    if (!nrst)                 is_first_idle <= 1'b1;
    else if (cstate != IDLE)   is_first_idle <= 1'b0;
end

always_comb begin : RESPONSE
    case (cstate)
        IDLE:                               cfg_response = is_first_idle ? RESP_IDLE : RESP_DONE;
        DECODE, IN_FEATURE, IN_KERNEL,
        IN_BIAS:                            cfg_response = RESP_INPUT;
        RUN:                                cfg_response = RESP_RUN;
        OUTPUT:                             cfg_response = RESP_OUTPUT;
        ERROR:                              cfg_response = RESP_ERROR;
        default:                            cfg_response = RESP_IDLE;
    endcase
end

// ----------------------------------------------------------------------------
// Ping-Pong
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : PING_PONG
    if (!nrst)
        is_fmem0_in <= 1'b1;
    else if (cmd_done && !ctrl_skip && !ctrl_input)
        is_fmem0_in <= ~is_fmem0_in;
end
