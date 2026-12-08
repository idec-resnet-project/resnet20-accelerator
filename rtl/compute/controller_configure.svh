// ----------------------------------------------------------------------------
// Command bits
// ----------------------------------------------------------------------------
assign op_input  = inst[0];
assign op_output = inst[1];
assign op_gap    = inst[2];
assign op_pool   = inst[3];
assign op_relu   = inst[4];
assign op_res    = inst[5];
assign op_mac    = inst[6];
assign op_skip   = inst[7];
assign op_stride = inst[8];             
assign op_pad    = inst[9];
assign op_w      = inst[15:10];         
assign op_c      = inst[27:22];         

// ----------------------------------------------------------------------------
// Latch command
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : LATCH_INST
    if (!nrst)
        inst <= '0;
    else if (((cstate == IDLE) || (cstate == ERROR)) && cfg_enable)
        inst <= cfg;                    
end

// ----------------------------------------------------------------------------
// Layer size
// ----------------------------------------------------------------------------
logic [CDW-1:0]  d_fw, d_fc, d_kw, d_ow, d_oc;
logic [7:0]      d_ow_raw;
logic [6:0]      d_W, d_K, d_OW;        
logic [6:0]      d_C, d_OC;

assign d_fw     = op_input ? op_w : cur_w;
assign d_fc     = op_input ? op_c : cur_c;
assign d_kw     = op_mac   ? op_w : '0;
assign d_ow_raw = ({2'b00, cur_w} - {2'b00, op_w} + {6'b0, op_pad, 1'b0}) >> op_stride;
assign d_ow     = op_mac ? d_ow_raw[CDW-1:0] : d_fw;
assign d_oc     = op_mac ? op_c : d_fc;

assign d_W    = {1'b0, d_fw} + 7'd1;
assign d_K    = {1'b0, d_kw} + 7'd1;
assign d_OW   = {1'b0, d_ow} + 7'd1;
assign d_C    = {1'b0, d_fc} + 7'd1;
assign d_OC   = {1'b0, d_oc} + 7'd1;

// ----------------------------------------------------------------------------
// DECODE pipeline  (5 clocks)
// ----------------------------------------------------------------------------
logic [2:0]      dec_step;
logic            decode_last;           
logic [CDW-1:0]  s_fw, s_fc, s_kw, s_ow, s_oc;
logic [6:0]      s_W, s_K, s_OW, s_C, s_OC;
logic [15:0]     p_hw, p_ohw, p_ck, p_taps;
logic [31:0]     p_hwc, p_ohwoc, p_kern;

assign decode_last = (cstate == DECODE) && (dec_step == 3'd4);

always_ff @(posedge clk or negedge nrst) begin : DECODE_STEP
    if (!nrst)                  dec_step <= 3'd0;
    else if (cstate != DECODE)  dec_step <= 3'd0;
    else if (!decode_last)      dec_step <= dec_step + 3'd1;
end

always_ff @(posedge clk) begin : DECODE_PIPE
    if (cstate == DECODE) begin
        case (dec_step)
            3'd0: begin
                s_fw <= d_fw;  s_fc <= d_fc;  s_kw <= d_kw;  s_ow <= d_ow;  s_oc <= d_oc;
                s_W  <= d_W;   s_K  <= d_K;   s_OW <= d_OW;  s_C  <= d_C;   s_OC <= d_OC;
            end
            3'd1: begin
                p_hw  <= s_W  * s_W;
                p_ohw <= s_OW * s_OW;
                p_ck  <= s_C  * s_K;
            end
            3'd2: begin
                p_taps  <= p_ck  * s_K;
                p_hwc   <= p_hw  * s_C;
                p_ohwoc <= p_ohw * s_OC;
            end
            3'd3: p_kern <= p_taps * s_OC;
            default: ;
        endcase
    end
end

// ----------------------------------------------------------------------------
// Layer settings
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : DECODE_SIZE
    if (!nrst) begin
        ctrl_fw <= '0;  ctrl_fc <= '0;  ctrl_kw <= '0;
        ctrl_ow <= '0;  ctrl_oc <= '0;  next_w  <= '0;
        ctrl_stride <= 1'b0;  ctrl_padding <= 1'b0;
        ctrl_skip   <= 1'b0;  ctrl_input   <= 1'b0;  ctrl_output <= 1'b0;
        ctrl_hw     <= '0;
        len_feature <= '0;  len_kernel <= '0;  len_bias <= '0;  len_output <= '0;
        mac_enable  <= 1'b0;  residual_enable <= 1'b0;  relu_enable <= 1'b0;
        pooling_enable <= 1'b0;  gap_enable <= 1'b0;
        mac_iteration  <= '0;    gap_iteration <= '0;
    end else if (decode_last) begin
        ctrl_fw      <= s_fw;
        ctrl_fc      <= s_fc;
        ctrl_kw      <= s_kw;
        ctrl_ow      <= s_ow;
        ctrl_oc      <= s_oc;
        next_w       <= op_gap ? '0 : s_ow;          
        ctrl_stride  <= op_stride & op_mac;
        ctrl_padding <= op_pad    & op_mac;
        ctrl_skip    <= op_skip;
        ctrl_input   <= op_input;
        ctrl_output  <= op_output;
        ctrl_hw      <= p_hw[12:0];

        len_feature  <= p_hwc - 1;                                   
        len_kernel   <= p_kern - 1;                                  
        len_bias     <= {{(BITWIDTH_CNT-CDW){1'b0}}, s_oc};          
        len_output   <= op_gap ? {{(BITWIDTH_CNT-CDW){1'b0}}, s_oc}  
                               : p_ohwoc - 1;                        

        mac_enable      <= op_mac;
        residual_enable <= op_res & op_mac;          
        relu_enable     <= op_relu;
        pooling_enable  <= op_pool;
        gap_enable      <= op_gap;
        mac_iteration   <= p_taps;                   
        gap_iteration   <= p_ohw;
    end
end

assign pooling_iteration  = 4;                       
assign is_skip_connection = residual_enable;

// ----------------------------------------------------------------------------
// Current feature map size
// ----------------------------------------------------------------------------
always_ff @(posedge clk or negedge nrst) begin : CURRENT_MAP
    if (!nrst) begin
        cur_w <= '0;
        cur_c <= '0;
    end else if (cmd_done && !ctrl_skip) begin
        cur_w <= next_w;
        cur_c <= ctrl_oc;
    end
end
