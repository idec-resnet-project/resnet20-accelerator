// ----------------------------------------------------------------------------
// RUN loop  (oc → oy → ox → ic → ky → kx)
// ----------------------------------------------------------------------------
logic [CDW-1:0]              lp_kx, lp_ky, lp_ic, lp_ox, lp_oy, lp_oc;
logic [15:0]                 lp_tap;     
logic [BITWIDTH_CNT-1:0]     lp_icb;     
logic [BITWIDTH_CNT-1:0]     lp_kb;     
logic [BITWIDTH_CNT-1:0]     lp_pix;     
logic [BITWIDTH_CNT-1:0]     lp_seq;     
logic                        issue_done; 
logic                        issue;     

logic kx_last, ky_last, ic_last, ox_last, oy_last, oc_last;
logic k_last, tap_last, row_last, img_last, last_issue;

assign issue    = (cstate == RUN) & ~issue_done;

assign kx_last  = (lp_kx == ctrl_kw);
assign ky_last  = (lp_ky == ctrl_kw);
assign ic_last  = (lp_ic == ctrl_fc);
assign ox_last  = (lp_ox == ctrl_ow);
assign oy_last  = (lp_oy == ctrl_ow);
assign oc_last  = (lp_oc == ctrl_oc);
assign k_last   = kx_last & ky_last;                 
assign tap_last = k_last  & ic_last;                
assign row_last = tap_last & ox_last;
assign img_last = row_last & oy_last;                
assign last_issue = mac_enable ? (img_last & oc_last)
                               : (lp_seq == len_feature);

always_ff @(posedge clk or negedge nrst) begin : RUN_LOOP
    if (!nrst) begin
        lp_kx <= '0;  lp_ky <= '0;  lp_ic <= '0;
        lp_ox <= '0;  lp_oy <= '0;  lp_oc <= '0;
        lp_tap <= '0; lp_icb <= '0; lp_kb <= '0; lp_pix <= '0; lp_seq <= '0;
        issue_done <= 1'b0;
    end else if (cstate != RUN) begin                
        lp_kx <= '0;  lp_ky <= '0;  lp_ic <= '0;
        lp_ox <= '0;  lp_oy <= '0;  lp_oc <= '0;
        lp_tap <= '0; lp_icb <= '0; lp_kb <= '0; lp_pix <= '0; lp_seq <= '0;
        issue_done <= 1'b0;
    end else if (issue) begin
        if (last_issue) issue_done <= 1'b1;

        if (mac_enable) begin
            lp_kx  <= kx_last ? '0 : lp_kx + 1'b1;
            if (kx_last)  lp_ky <= ky_last ? '0 : lp_ky + 1'b1;
            if (k_last)   lp_ic <= ic_last ? '0 : lp_ic + 1'b1;
            if (tap_last) lp_ox <= ox_last ? '0 : lp_ox + 1'b1;
            if (row_last) lp_oy <= oy_last ? '0 : lp_oy + 1'b1;
            if (img_last) lp_oc <= lp_oc + 1'b1;

            lp_tap <= tap_last ? '0 : lp_tap + 1'b1;
            if (tap_last)    lp_icb <= '0;
            else if (k_last) lp_icb <= lp_icb + ctrl_hw;
            if (tap_last)    lp_pix <= lp_pix + 1'b1;
            if (img_last)    lp_kb  <= lp_kb + mac_iteration;
        end else begin
            lp_seq <= lp_seq + 1'b1;
        end
    end
end

// ----------------------------------------------------------------------------
// Input position · padding
// ----------------------------------------------------------------------------
logic [8:0] oy_s, ox_s, iy, ix;
logic       zero_y, zero_x;
assign oy_s   = {3'b000, lp_oy} << ctrl_stride;
assign ox_s   = {3'b000, lp_ox} << ctrl_stride;
assign iy     = oy_s + {3'b000, lp_ky} - {8'b0, ctrl_padding};
assign ix     = ox_s + {3'b000, lp_kx} - {8'b0, ctrl_padding};
assign zero_y = iy[8] | (iy[7:0] > {2'b00, ctrl_fw});
assign zero_x = ix[8] | (ix[7:0] > {2'b00, ctrl_fw});

// ----------------------------------------------------------------------------
// Address
// ----------------------------------------------------------------------------
logic [BITWIDTH_CNT-1:0] f_addr, k_addr, r_addr, b_addr;
logic [6:0]              ctrl_W;
assign ctrl_W = {1'b0, ctrl_fw} + 7'd1;
assign f_addr = mac_enable ? (lp_icb + iy[7:0] * ctrl_W + ix[7:0]) : lp_seq;
assign k_addr = lp_kb + lp_tap;
assign r_addr = mac_enable ? lp_pix : lp_seq;
assign b_addr = {{(BITWIDTH_CNT-CDW){1'b0}}, lp_oc};

// ----------------------------------------------------------------------------
// Pipeline  (address → in_enable / is_zero)
// ----------------------------------------------------------------------------
logic                            s1_valid, s1_zero;
logic [BRAM_FEATRE_CAPACITY-1:0] s1_faddr, s1_raddr;
logic [BRAM_KERNEL_CAPACITY-1:0] s1_kaddr;
logic [BRAM_BIAS_CAPACITY-1:0]   s1_baddr;

always_ff @(posedge clk or negedge nrst) begin : STAGE1
    if (!nrst) begin
        s1_valid <= 1'b0;  s1_zero <= 1'b0;
        s1_faddr <= '0;    s1_kaddr <= '0;  s1_baddr <= '0;  s1_raddr <= '0;
    end else begin
        s1_valid <= issue;
        s1_zero  <= issue & mac_enable & (zero_y | zero_x);
        s1_faddr <= f_addr[BRAM_FEATRE_CAPACITY-1:0];
        s1_kaddr <= k_addr[BRAM_KERNEL_CAPACITY-1:0];
        s1_baddr <= b_addr[BRAM_BIAS_CAPACITY-1:0];
        s1_raddr <= r_addr[BRAM_FEATRE_CAPACITY-1:0];
    end
end

always_ff @(posedge clk or negedge nrst) begin : STAGE2
    if (!nrst) begin
        in_enable <= 1'b0;
        is_zero   <= 1'b0;
    end else begin
        in_enable <= s1_valid;
        is_zero   <= s1_zero;
    end
end

// ----------------------------------------------------------------------------
// Read address
// ----------------------------------------------------------------------------
assign fmem_rd_addr[0] = (cstate == OUTPUT) ? out_rd_addr : s1_faddr;
assign fmem_rd_addr[1] = (cstate == OUTPUT) ? out_rd_addr : s1_faddr;
assign kmem_rd_addr    = s1_kaddr;
assign bmem_rd_addr    = s1_baddr;
assign rmem_rd_addr    = s1_raddr;

// ----------------------------------------------------------------------------
// Write enable · address
// ----------------------------------------------------------------------------
logic core_wr_fb;
assign core_wr_fb = (cstate == RUN) & out_enable & ~ctrl_skip;

assign is_feature_in     = (cstate == IN_FEATURE);
assign fmem_wr_enable[0] = is_feature_in ? (dma_feature_hk &  is_fmem0_in) : (core_wr_fb & ~is_fmem0_in);
assign fmem_wr_enable[1] = is_feature_in ? (dma_feature_hk & ~is_fmem0_in) : (core_wr_fb &  is_fmem0_in);
assign fmem_wr_addr[0]   = is_feature_in ? cnt_feature[BRAM_FEATRE_CAPACITY-1:0]
                                         : cnt_output [BRAM_FEATRE_CAPACITY-1:0];
assign fmem_wr_addr[1]   = fmem_wr_addr[0];

assign kmem_wr_enable    = dma_kernel_hk;
assign kmem_wr_addr      = cnt_kernel[BRAM_KERNEL_CAPACITY-1:0];
assign bmem_wr_enable    = dma_bias_hk;
assign bmem_wr_addr      = cnt_bias[BRAM_BIAS_CAPACITY-1:0];

assign rmem_wr_enable    = (cstate == RUN) & out_enable & ctrl_skip;
assign rmem_wr_addr      = cnt_output[BRAM_FEATRE_CAPACITY-1:0];
