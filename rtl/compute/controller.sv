// =============================================================================
// controller.sv  -  ResNet-20 accelerator controller (Jihye, v0.7-S2, 100 MHz)
// Branch: feat/memory-jihye-1.0.0
// v0.7-S1 : all registers moved negedge -> posedge (same clock edge as BRAM / core).
//        - DMA handshakes are counted directly (hk_*), the posedge copies hk_*_p are removed
//        - core result write (fb / rb) is combinational on out_enable (same posedge as out_data)
//        - result read pointer advances on out_load (was out_load_p)
// v0.7-S2 : pipelining for 100 MHz (S1 at 100 MHz: WNS -3.064 ns)
//        - RUN read addresses: 2 more register stages (feature: partial sums -> feat_addr_q;
//          kernel / bias / residual: 2-deep delay); in_enable / is_zero delayed by the same 2
//        - DECODE 4 cycles: sizes -> squares -> products -> lengths (one multiplier level each)
//        - RUN exit on a down-counter (rem_output == 0) instead of cnt_output == len_output
//        Transaction order (BRAM writes, core inputs, result stream) unchanged vs v0.6;
//        cost: +2 cycles per command (DECODE) and +2 cycles pipeline fill per RUN.
//
// Role
//   Takes one 32-bit config command (PS -> axi_lite_reg) and drives the control
//   signals and BRAM addresses for that layer. It never touches data; the data
//   MUX is in top_bottleneck.sv.
//
// Flow per command
//   IDLE -> DECODE (4 cycles) -> (IN_FEATURE | IN_KERNEL -> IN_BIAS) -> RUN -> (OUTPUT) -> IDLE
//
// Code map (same numbering as the Notion code analysis page)
//   [1] Ports / parameters
//   [2] Config  : latch command bits (IDLE + cfg_enable), fix sizes in DECODE
//   [3] Length  : len_* / tap_count / gap_count, once per command in DECODE (4 cycles,
//                 all multipliers are here); RUN issue sequencer (6 nested counters)
//   [4] FSM     : next state (one-hot, 2-process)
//   [5] Counter : cnt_* per state (+1 on handshake / issue / out_enable)
//   [6] DMA     : ready = current state, handshake, result stream (TLAST in unused)
//   [7] Core    : *_enable, *_iteration, in_enable (3-cycle delayed), is_zero
//   [8] BRAM    : write enable/address, ping-pong, read addresses (adders only)
//   [9] Response: cfg_response
//
// Memory layout (dense, same order as the DMA stream)
//   feature [ic][y][x]  addr = (ic*W + y)*W + x   (no gaps)
//   kernel  [oc][ic][ky][kx]                       (max 36,864 words, 32K + 4K in buffer.v)
//   bias    [oc]
//   result  [oc][y][x]  (core output order)
//
// Timing (v0.6 at 50 MHz, negedge: OOC place & route WNS +2.081 ns, worst path = FB read address)
//   - v0.7-S1: registers posedge like BRAM/core -> controller -> BRAM is a full-cycle path.
//     100 MHz OOC: WNS -3.064 ns, worst = counters -> next-state -> feature address (13.1 ns),
//     then DECODE multiply -> len_output (-0.571 ns).
//   - v0.7-S2: RUN issue i -> (cycle i) counters, partial sums p_* -> (i+1) feat_addr_q, k2/b2/o2
//     -> (i+2) BRAM address -> (i+3) BRAM data + in_enable / is_zero at the core.
//     Every BRAM read address comes straight from a register.
//   - DECODE takes 2 cycles (+1 cycle per command): cycle 1 registers the sizes and
//     the partial products (squares, Cin*Cout), cycle 2 one multiply each for the
//     lengths. No path has more than one multiplier.
//
// Verified: v0.6 ResNet-20 full TB (tb_axi_bottleneck_lhs) SNR 52.40 dB, stepbystep_lhs 4/4 PASS
// On-board : 2026-12-07, ZedBoard (PS + AXI DMA + this controller + core_lhs), branch
//           feat/memory-jihye-1.1.0 (76e3f33): 50 CIFAR-10 images 37/50 (74%, same as the
//           PC Q5.10 golden model), 1.19 fps; Block Design BRAM 42.5 / LUT 1,534 / WNS +1.610 ns
//           (same as v0.5); transaction-order equivalent to v0.5 (30 commands, 78.7M events)
//           50 MHz OOC place & route: WNS +2.081 ns, BRAM 42.5 / DSP 7 / LUT 1,479 / FF 1,279
// History : Notion "Jihye's Controller" (v0.1 ~ v0.6)
// TODO    : pooling schedule, TLAST check / ERROR entry
// =============================================================================
// [1] Ports / parameters
module controller #(
    parameter integer CONFIG_BITWIDTH            = 32,
    parameter integer CONFIG_DATA_BITWIDTH       = 6,
    parameter integer BITWIDTH_MAC_ITERATION     = 16,
    parameter integer BITWIDTH_POOLING_ITERATION = 16,
    parameter integer BITWIDTH_GAP_ITERATION     = 16,
    parameter integer BRAM_FEATRE_CAPACITY       = 14,
    parameter integer BRAM_KERNEL_CAPACITY       = 16,
    parameter integer BRAM_BIAS_CAPACITY         = 6,
    parameter integer ADDR_BITWIDTH              = 3   // unused (kept for top compatibility)
)(
    // ---- clock / reset ----
    input  wire clk, nrst,             // s_axi_aclk; nrst = active-low async reset
                                       // all registers posedge (same edge as BRAM / core)
    // ---- command (PS -> axi_lite_reg -> controller) ----
    input  wire cfg_enable,            // 1-cycle pulse when PS writes a command; accepted in IDLE / ERROR
    input  wire [CONFIG_BITWIDTH-1:0] cfg,
                                       // [0] input [1] output [2] GAP [3] pool [4] ReLU [5] residual
                                       // [6] MAC [7] is_skip [8] stride-1 [9] padding
                                       // [15:10] W-1 (MAC: K-1)  [21:16] H-1 (unused, W = H)
                                       // [27:22] C-1 (MAC: Cout-1)
    output reg  [3:0] cfg_response,    // PS reads it at [31:28]: 0 IDLE, 1 DONE, 2 INPUT, 4 RUN, 6 OUTPUT, 8 ERROR
    // ---- core control ----
    output reg  mac_enable, residual_enable, relu_enable, pooling_enable, gap_enable,
                                       // function enables from cfg, held for the whole command
    output wire [BITWIDTH_MAC_ITERATION-1:0] mac_iteration,         // taps per output pixel = K*K*Cin
    output wire [BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration, // PROVISIONAL (pooling not scheduled)
    output wire [BITWIDTH_GAP_ITERATION-1:0] gap_iteration,         // pixels averaged per channel = OW*OW
    output reg  is_fmem0_in,           // ping-pong select: DMA/core writes and result DMA use FB[is_fmem0_in],
                                       // core reads FB[~is_fmem0_in]
    output wire is_feature_in,         // 1 in IN_FEATURE (top: FB write data = DMA feature, else core result)
    output wire output_init_flag,      // OUTPUT stage 1: top preloads result TDATA with word 0
    output wire in_enable,             // core input valid, 1 cycle after the issue (BRAM read latency)
    output reg  is_zero,               // top: in_data = is_zero ? 0 : FB data (aligned with in_enable)
    output wire is_skip_connection,    // = residual command (exported for top/debug)
    input  wire out_enable,            // core output valid; one pulse = one result word.
                                       // RUN ends on the count, so any core latency works
    // ---- DMA input streams (AXI-Stream slave) ----
    //   ready = 1 only in its own state (IN_FEATURE / IN_KERNEL / IN_BIAS)
    //   *_last is not used: the end of each stream is cnt_* == len_*, so the PS DMA length
    //   must equal the controller length (W*W*Cin, K*K*Cin*Cout, Cout words)
    input  wire dma_feature_valid,
    output wire dma_feature_ready,
    input  wire dma_feature_last,      // unused
    input  wire dma_kernel_valid,
    output wire dma_kernel_ready,
    input  wire dma_kernel_last,       // unused
    input  wire dma_bias_valid,
    output wire dma_bias_ready,
    input  wire dma_bias_last,         // unused
    // ---- DMA result stream (AXI-Stream master, data path in top_bottleneck) ----
    output wire dma_result_valid,      // 1 in OUTPUT from stage 2
    input  wire dma_result_ready,
    output wire dma_result_last,       // TLAST on the final word (cnt_dma_output == len_output)
    // ---- BRAM ports (addresses are word addresses, dense layout) ----
    output wire fmem_wr_enable[0:1],   // feature BRAM FB0/FB1: DMA input or core result
    output wire [BRAM_FEATRE_CAPACITY-1:0] fmem_wr_addr[0:1],
    output wire [BRAM_FEATRE_CAPACITY-1:0] fmem_rd_addr[0:1],  // core input (RUN) or result DMA (OUTPUT)
    output wire kmem_wr_enable,        // kernel BRAM: written in DMA order [oc][ic][ky][kx]
    output wire [BRAM_KERNEL_CAPACITY-1:0] kmem_wr_addr, kmem_rd_addr,
    output wire bmem_wr_enable,        // bias BRAM: written in DMA order, read by current oc
    output wire [BRAM_BIAS_CAPACITY-1:0] bmem_wr_addr, bmem_rd_addr,
    // residual BRAM (RB): written by SKIP commands, read at the last tap of each output pixel
    output wire rmem_wr_enable,
    output wire [BRAM_FEATRE_CAPACITY-1:0] rmem_wr_addr, rmem_rd_addr
);
    // [4] One-hot states, [9] response codes
    localparam [7:0] IDLE = 8'h01, DECODE = 8'h02,
        IN_FEATURE = 8'h04, IN_KERNEL = 8'h08,
        IN_BIAS = 8'h10, RUN = 8'h20, OUTPUT = 8'h40, ERROR = 8'h80;
    localparam [3:0] RESP_IDLE=4'h0, RESP_DONE=4'h1,
        RESP_INPUT=4'h2, RESP_RUN=4'h4,
        RESP_OUTPUT=4'h6, RESP_ERROR=4'h8;

    reg [7:0] cstate, nstate;
    reg seen_command;
    reg cfg_input_enable, cfg_output_enable, cfg_is_skip, cfg_stride, cfg_padding;
    reg [5:0] size_w, size_h, size_c;
    reg [5:0] fw, fc, kw, kc, ow, oc;   // 0-based: input W,Cin / kernel K,Cout / output W,Cout
    reg [5:0] nw, nc;                   // 0-based size of the map the next main-path command reads
    wire [5:0] conv_ow = ( {26'd0,nw} + (cfg_padding ? 32'd2 : 32'd0) - {26'd0,size_w} ) >> cfg_stride;

    // ------------------------------------------------------------------
    // [2] Sizes this command will use, loaded into fw..oc at the end of DECODE.
    // [3] Products of these sizes (counts, taps) are computed from them and
    //     registered at the end of DECODE, once per command.
    // ------------------------------------------------------------------
    reg  [5:0] fw_n, fc_n, kw_n, kc_n, ow_n, oc_n;
    always @* begin
        fw_n = fw; fc_n = fc; kw_n = kw; kc_n = kc; ow_n = ow; oc_n = oc;
        if (cfg_input_enable) begin
            fw_n = size_w; fc_n = size_c; ow_n = size_w; oc_n = size_c;
        end else if (mac_enable) begin
            kw_n = size_w; kc_n = size_c; fw_n = nw; fc_n = nc; ow_n = conv_ow; oc_n = size_c;
        end else begin
            fw_n = nw; fc_n = nc; ow_n = nw; oc_n = nc;
        end
    end
    // [3] DECODE, one register level per cycle (dec_ph = 0..3):
    //   0: sizes fw..oc <= *_n      1: squares from registered sizes
    //   2: products (one multiplier) 3: lengths = product - 1
    reg  [1:0]  dec_ph;
    reg  [12:0] sq_f, sq_k, sq_o, cc;                // W*W, K*K, OW*OW, Cin*Cout (<= 64*64)
    wire [31:0] sq_f32 = {19'd0, sq_f};               // width-safe copy for any AW
    wire [12:0] sq_f_1 = ({7'd0,fw}+13'd1)*({7'd0,fw}+13'd1);
    wire [12:0] sq_k_1 = ({7'd0,kw}+13'd1)*({7'd0,kw}+13'd1);
    wire [12:0] sq_o_1 = ({7'd0,ow}+13'd1)*({7'd0,ow}+13'd1);
    wire [12:0] cc_1   = ({7'd0,fc}+13'd1)*({7'd0,kc}+13'd1);
    wire [24:0] feature_count_2 = {12'd0,sq_f} * ({19'd0,fc}+25'd1);
    wire [24:0] kernel_count_2  = {12'd0,sq_k} * {12'd0,cc};
    wire [24:0] tap_count_2     = {12'd0,sq_k} * ({19'd0,fc}+25'd1);
    wire [24:0] output_count_2  = gap_enable ? ({19'd0,oc}+25'd1) :
                                 (mac_enable ? {12'd0,sq_o} * ({19'd0,oc}+25'd1) : feature_count_2);
    reg  [24:0] p_feature, p_kernel, p_tap, p_output;  // DECODE cycle 2 products

    // ------------------------------------------------------------------
    // [3] Lengths (registered, valid from the first cycle after DECODE)
    // ------------------------------------------------------------------
    reg [31:0] cnt_feature, cnt_kernel, cnt_bias, cnt_run, cnt_output, cnt_dma_output;
    // widths: 6-bit size fields -> kernel_count <= 64^4 = 2^24, taps <= 2^18, gap <= 2^12
    reg [23:0] len_feature, len_kernel, len_bias, len_output;
    reg [23:0] rem_output;   // results left in RUN (= len_output - cnt_output): RUN exit on 0
    reg [17:0] tap_count;
    reg [12:0] gap_count;

    wire [31:0] tap_count32 = {14'd0, tap_count};
    wire [31:0] gap_count32 = {19'd0, gap_count};
    assign mac_iteration     = mac_enable ? tap_count32[BITWIDTH_MAC_ITERATION-1:0] : '0;
    assign pooling_iteration = (ow+32'd1); // PROVISIONAL
    assign gap_iteration     = gap_enable ? gap_count32[BITWIDTH_GAP_ITERATION-1:0] : '0;

    // ------------------------------------------------------------------
    // [6] DMA input (ready = state)
    // ------------------------------------------------------------------
    assign dma_feature_ready = (cstate == IN_FEATURE);
    assign dma_kernel_ready  = (cstate == IN_KERNEL);
    assign dma_bias_ready    = (cstate == IN_BIAS);
    // Handshake = valid & ready at the posedge (AXIS definition). BRAM writes, counters and
    // FSM all see it on the same posedge.
    wire hk_feature = dma_feature_valid && dma_feature_ready;
    wire hk_kernel  = dma_kernel_valid  && dma_kernel_ready;
    wire hk_bias    = dma_bias_valid    && dma_bias_ready;
    assign is_feature_in = (cstate == IN_FEATURE);

    // [6] Result stream. top_bottleneck registers TDATA (posedge) on
    // (handshake | output_init_flag) from FB[is_fmem0_in] doutb, so the read
    // address runs one word ahead of the word being presented.
    //   stage 0 : addr 0 issued            (BRAM fetches word 0)
    //   stage 1 : output_init_flag         (TDATA <- word 0, fetch word 1)
    //   stage 2 : TVALID; on handshake TDATA <- word k+1, fetch word k+2
    reg [1:0] out_stage;
    reg [BRAM_FEATRE_CAPACITY-1:0] out_ptr;
    assign dma_result_valid = (cstate == OUTPUT) && (out_stage == 2'd2);
    assign output_init_flag = (cstate == OUTPUT) && (out_stage == 2'd1);
    wire hk_output = dma_result_valid && dma_result_ready;
    assign dma_result_last  = dma_result_valid && (cnt_dma_output == len_output);
    wire out_load = hk_output || output_init_flag;            // TDATA load -> fetch next word
    wire [BRAM_FEATRE_CAPACITY-1:0] out_rd_addr = out_load ? out_ptr + 1'b1 : out_ptr;

    // ------------------------------------------------------------------
    // [3] RUN issue sequencer (one issue per cycle)
    //   MAC : for oc, for oy, for ox, { for ic, for ky, for kx : tap } [+ shortcut slot]
    //   else: linear over the feature map
    // ------------------------------------------------------------------
    reg [5:0] r_kx, r_ky, r_ic, r_ox, r_oy, r_oc;
    reg [31:0] r_lin;          // non-MAC linear index
    reg       issue_done;
    wire issue = (cstate == RUN) && !issue_done;

    wire c_kx = (r_kx == kw);
    wire c_ky = (r_ky == kw);
    wire c_ic = (r_ic == fc);
    wire c_ox = (r_ox == ow);
    wire c_oy = (r_oy == ow);
    wire c_oc = (r_oc == oc);
    wire tap_end   = c_kx && c_ky && c_ic;           // last tap of this output pixel
    wire pix_end   = mac_enable ? tap_end : 1'b1;
    wire all_end   = mac_enable ? (pix_end && c_ox && c_oy && c_oc) : (r_lin == len_feature);

    // [8] Read address of the current issue (adders only)
    //   feature  (ic*W + iy)*W + ix   = ch_base + row_w + ix,  row_w = oys_w + ky_w - pad_w
    //   kernel   oc*taps + tap index  = k_base + k_off           (read order == storage order)
    //   residual (oc*OW + oy)*OW + ox = o_lin                    (+1 per output pixel)
    // Address registers only need the BRAM address width: they are only added/subtracted and
    // then truncated, so the low AW bits equal the full-width products.
    localparam integer AW = (BRAM_KERNEL_CAPACITY > BRAM_FEATRE_CAPACITY) ? BRAM_KERNEL_CAPACITY : BRAM_FEATRE_CAPACITY;
    reg  [6:0]    c_w;                              // W   = fw+1
    reg  [AW-1:0] c_ww, c_sw, c_tap;                // W*W, stride*W, taps per output
    reg  [AW-1:0] ch_base, oys_w, ky_w, k_base, k_off, o_lin;

    wire signed [9:0] oys = cfg_stride ? $signed({3'd0, r_oy, 1'b0}) : $signed({4'd0, r_oy});
    wire signed [9:0] oxs = cfg_stride ? $signed({3'd0, r_ox, 1'b0}) : $signed({4'd0, r_ox});
    wire signed [9:0] iy = oys + $signed({4'd0, r_ky}) - (cfg_padding ? 10'sd1 : 10'sd0);
    wire signed [9:0] ix = oxs + $signed({4'd0, r_kx}) - (cfg_padding ? 10'sd1 : 10'sd0);
    wire        in_pad = (iy < 0) || (ix < 0) || (iy > $signed({4'd0, fw})) || (ix > $signed({4'd0, fw}));
    // in_pad of the current issue only drives is_zero (register->register). The address uses the
    // registered copy below: row_w = iy*W inside the map; padded tap -> address = ch_base,
    // data forced to 0 by is_zero.
    wire [AW-1:0] kern_addr     = k_base + k_off;
    wire [AW-1:0] out_index     = o_lin;

    // [8] Next-state values of the counters / bases the feature address depends on.
    //     The issue sequencer loads these every cycle, so the feature address of the
    //     next issue is computed here and registered (feat_addr_q).
    reg  [5:0]    kx_n, ky_n, ic_n, ox_n, oy_n;
    reg  [AW-1:0] ch_base_n, oys_w_n, ky_w_n;
    always @* begin
        kx_n = r_kx; ky_n = r_ky; ic_n = r_ic; ox_n = r_ox; oy_n = r_oy;
        ch_base_n = ch_base; oys_w_n = oys_w; ky_w_n = ky_w;
        if (cstate != RUN) begin
            kx_n = 0; ky_n = 0; ic_n = 0; ox_n = 0; oy_n = 0;
            ch_base_n = 0; oys_w_n = 0; ky_w_n = 0;
        end else if (issue && mac_enable) begin
            kx_n = c_kx ? 6'd0 : r_kx + 1;
            if (c_kx) begin
                ky_n   = c_ky ? 6'd0 : r_ky + 1;
                ky_w_n = c_ky ? {AW{1'b0}} : ky_w + {{(AW-7){1'b0}}, c_w};
            end
            if (c_kx && c_ky) begin
                ic_n      = c_ic ? 6'd0 : r_ic + 1;
                ch_base_n = c_ic ? {AW{1'b0}} : ch_base + c_ww;
            end
            if (pix_end) begin
                ox_n = c_ox ? 6'd0 : r_ox + 1;
                if (c_ox) begin
                    oy_n    = c_oy ? 6'd0 : r_oy + 1;
                    oys_w_n = c_oy ? {AW{1'b0}} : oys_w + c_sw;
                end
            end
        end
    end
    // [8] Feature read address pipeline (issue i in cycle i)
    //   cycle i  : p_ch = ch_base, p_rowix = row_w + ix, p_pad = in_pad, p_lin = r_lin  (registered)
    //   cycle i+1: feat_addr_q = p_pad ? p_ch : p_ch + p_rowix   (non-MAC: p_lin)     (registered)
    //   cycle i+2: feat_addr_q -> BRAM; data at the core in cycle i+3
    wire [AW-1:0] row_w = oys_w + ky_w - (cfg_padding ? {{(AW-7){1'b0}}, c_w} : {AW{1'b0}});
    reg  [AW-1:0] p_ch, p_rowix, p_lin;
    reg           p_pad;
    reg  [AW-1:0] feat_addr_q;                      // feature read address of issue i, in cycle i+2
    wire [31:0]   feat_addr     = {{(32-AW){1'b0}}, feat_addr_q};
    // kernel / bias / residual read addresses: same 2-cycle delay, straight from registers
    reg  [AW-1:0] k_addr1, k_addr2, o_addr1, o_addr2;
    reg  [5:0]    b_addr1, b_addr2;

    // [7] BRAM data arrives one cycle after the address; the address is issued 2 cycles after
    //     the issue -> in_enable / is_zero are the issue delayed by 3 cycles.
    reg in_en_1, in_en_2, in_en_q, is_zero_1, is_zero_2;
    assign in_enable = in_en_q;
    assign is_skip_connection = residual_enable;

    // ------------------------------------------------------------------
    // [8] BRAM control
    //   writes (DMA feature or core result) -> FB[is_fmem0_in]
    //   core reads FB[~is_fmem0_in], result DMA reads FB[is_fmem0_in]
    // ------------------------------------------------------------------
    // Core result write: out_enable / out_data are core registers, so the write is taken on
    // the next posedge directly (address = result count before this word).
    wire                            core_wr      = (cstate == RUN) && out_enable;
    wire                            core_wr_skip = cfg_is_skip;
    wire [BRAM_FEATRE_CAPACITY-1:0] core_wr_addr = cnt_output[BRAM_FEATRE_CAPACITY-1:0];
    reg                             toggle_pending;
    wire fb_wr = hk_feature || (core_wr && !core_wr_skip);
    wire [BRAM_FEATRE_CAPACITY-1:0] fb_wr_addr = hk_feature ? cnt_feature[BRAM_FEATRE_CAPACITY-1:0] : core_wr_addr;
    assign fmem_wr_enable[0] = fb_wr && !is_fmem0_in;
    assign fmem_wr_enable[1] = fb_wr &&  is_fmem0_in;
    assign fmem_wr_addr[0]   = fb_wr_addr;
    assign fmem_wr_addr[1]   = fb_wr_addr;
    wire [BRAM_FEATRE_CAPACITY-1:0] fb_rd_addr = (cstate == OUTPUT) ? out_rd_addr : feat_addr[BRAM_FEATRE_CAPACITY-1:0];
    assign fmem_rd_addr[0]   = fb_rd_addr;
    assign fmem_rd_addr[1]   = fb_rd_addr;
    assign kmem_wr_enable = hk_kernel;
    assign kmem_wr_addr   = cnt_kernel[BRAM_KERNEL_CAPACITY-1:0];
    assign kmem_rd_addr   = k_addr2[BRAM_KERNEL_CAPACITY-1:0];
    assign bmem_wr_enable = hk_bias;
    assign bmem_wr_addr   = cnt_bias[BRAM_BIAS_CAPACITY-1:0];
    assign bmem_rd_addr   = b_addr2[BRAM_BIAS_CAPACITY-1:0];
    assign rmem_wr_enable = core_wr && core_wr_skip;
    assign rmem_wr_addr   = core_wr_addr;
    assign rmem_rd_addr   = o_addr2[BRAM_FEATRE_CAPACITY-1:0];

    // ------------------------------------------------------------------
    // [9] Response
    // ------------------------------------------------------------------
    always @* begin
        case (cstate)
            IDLE: cfg_response = seen_command ? RESP_DONE : RESP_IDLE;
            DECODE, IN_FEATURE, IN_KERNEL, IN_BIAS: cfg_response = RESP_INPUT;
            RUN: cfg_response = RESP_RUN;
            OUTPUT: cfg_response = RESP_OUTPUT;
            default: cfg_response = RESP_ERROR;
        endcase
    end

    // ------------------------------------------------------------------
    // [4] FSM next state
    // ------------------------------------------------------------------
    always @* begin
        nstate = cstate;
        case (cstate)
            IDLE: if (cfg_enable) nstate = DECODE;
            DECODE: begin
                if (dec_ph != 2'd3) nstate = DECODE;   // 4 cycles
                else if (cfg_input_enable) nstate = IN_FEATURE;
                else if (mac_enable) nstate = IN_KERNEL;
                else nstate = RUN;
            end
            IN_FEATURE: if (hk_feature && cnt_feature == len_feature)
                nstate = mac_enable ? IN_KERNEL : ((cfg_is_skip || gap_enable || relu_enable || residual_enable || pooling_enable) ? RUN : IDLE);
            IN_KERNEL: if (hk_kernel && cnt_kernel == len_kernel) nstate = IN_BIAS;
            IN_BIAS: if (hk_bias && cnt_bias == len_bias) nstate = RUN;
            RUN: if (out_enable && rem_output == 24'd0)
                nstate = cfg_output_enable ? OUTPUT : IDLE;
            OUTPUT: if (hk_output && cnt_dma_output == len_output) nstate = IDLE;
            ERROR: if (cfg_enable) nstate = DECODE;
            default: nstate = ERROR;
        endcase
    end

    // ------------------------------------------------------------------
    // Registers (posedge, active-low async reset)
    //   [2] config, [3] lengths / sequencer, [5] counters, [8] addresses / ping-pong
    // ------------------------------------------------------------------
    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            cstate <= IDLE;
            seen_command <= 1'b0;
            cfg_input_enable <= 0; cfg_output_enable <= 0; cfg_is_skip <= 0;
            cfg_stride <= 0; cfg_padding <= 0;
            mac_enable <= 0; residual_enable <= 0; relu_enable <= 0;
            pooling_enable <= 0; gap_enable <= 0;
            size_w <= 0; size_h <= 0; size_c <= 0;
            fw <= 0; fc <= 0; kw <= 0; kc <= 0; ow <= 0; oc <= 0;
            nw <= 0; nc <= 0;
            out_stage <= 2'd0; out_ptr <= '0;
            r_kx <= 0; r_ky <= 0; r_ic <= 0; r_ox <= 0; r_oy <= 0; r_oc <= 0;
            r_lin <= 0; issue_done <= 0; in_en_q <= 0; is_zero <= 0;
            in_en_1 <= 0; in_en_2 <= 0; is_zero_1 <= 0; is_zero_2 <= 0;
            p_ch <= 0; p_rowix <= 0; p_lin <= 0; p_pad <= 0;
            k_addr1 <= 0; k_addr2 <= 0; o_addr1 <= 0; o_addr2 <= 0; b_addr1 <= 0; b_addr2 <= 0;
            toggle_pending <= 1'b0;
            is_fmem0_in <= 0;
            cnt_feature <= 0; cnt_kernel <= 0; cnt_bias <= 0;
            cnt_run <= 0; cnt_output <= 0; cnt_dma_output <= 0;
            // reset values = lengths of an all-zero size
            len_feature <= 0; len_kernel <= 0; len_bias <= 0; len_output <= 0; rem_output <= 0;
            p_feature <= 25'd1; p_kernel <= 25'd1; p_tap <= 25'd1; p_output <= 25'd1;
            tap_count <= 18'd1; gap_count <= 13'd1;
            c_w <= 7'd1; c_ww <= 1; c_sw <= 1; c_tap <= 1;
            ch_base <= 0; oys_w <= 0; ky_w <= 0; k_base <= 0; k_off <= 0; o_lin <= 0;
            feat_addr_q <= 0;
            dec_ph <= 2'd0; sq_f <= 13'd1; sq_k <= 13'd1; sq_o <= 13'd1; cc <= 13'd1;
        end else begin
            cstate <= nstate;
            // [2] latch the command bits once per command
            if (cstate == IDLE && cfg_enable) begin
                seen_command <= 1'b1;
                cfg_input_enable <= cfg[0]; cfg_output_enable <= cfg[1];
                gap_enable <= cfg[2]; pooling_enable <= cfg[3];
                relu_enable <= cfg[4]; residual_enable <= cfg[5];
                mac_enable <= cfg[6]; cfg_is_skip <= cfg[7];
                cfg_stride <= cfg[8]; cfg_padding <= cfg[9];
                size_w <= cfg[15:10]; size_h <= cfg[21:16]; size_c <= cfg[27:22];
            end
            // [2] sizes, [3] lengths (DECODE cycles 0..3)
            dec_ph <= (cstate == DECODE) ? dec_ph + 2'd1 : 2'd0;
            if (cstate == DECODE && dec_ph == 2'd0) begin
                fw <= fw_n; fc <= fc_n; kw <= kw_n; kc <= kc_n; ow <= ow_n; oc <= oc_n;
                if (cfg_input_enable) begin
                    nw <= size_w; nc <= size_c;
                end else if (mac_enable && !cfg_is_skip) begin
                    nw <= gap_enable ? 6'd0 : conv_ow;
                    nc <= size_c;
                end
                // [8] address strides that need no multiplier
                c_w   <= {1'b0, fw_n} + 7'd1;
                c_sw  <= cfg_stride  ? (({{(AW-6){1'b0}}, fw_n} + 1) << 1) : ({{(AW-6){1'b0}}, fw_n} + 1);
            end
            if (cstate == DECODE && dec_ph == 2'd1) begin
                sq_f <= sq_f_1; sq_k <= sq_k_1; sq_o <= sq_o_1; cc <= cc_1;
            end
            if (cstate == DECODE && dec_ph == 2'd2) begin
                p_feature <= feature_count_2; p_kernel <= kernel_count_2;
                p_tap     <= tap_count_2;     p_output <= output_count_2;
            end
            if (cstate == DECODE && dec_ph == 2'd3) begin
                len_feature <= p_feature[23:0] - 1'b1;
                len_kernel  <= p_kernel[23:0]  - 1'b1;
                len_bias    <= {18'd0, kc};               // (kc+1)-1
                len_output  <= p_output[23:0]  - 1'b1;
                rem_output  <= p_output[23:0]  - 1'b1;
                tap_count   <= p_tap[17:0];
                gap_count   <= sq_o;
                c_ww  <= sq_f32[AW-1:0];
                c_tap <= p_tap[AW-1:0];
            end
            if (cstate == RUN && out_enable) rem_output <= rem_output - 1'b1;
            if (cstate == RUN && nstate != RUN && gap_enable) begin
                ow <= 0;
                gap_count <= 13'd1;                       // (0+1)*(0+1) after ow <= 0
            end

            // [8] Ping-pong: switch after a command that wrote FB (INPUT, main-path
            // RUN, OUTPUT). The last write lands on the posedge that leaves the state,
            // the select switches one cycle later.
            toggle_pending <= (cstate == IN_FEATURE && nstate == IDLE) ||
                              (cstate == RUN    && nstate == IDLE && !cfg_is_skip) ||
                              (cstate == OUTPUT && nstate == IDLE && !cfg_is_skip);
            if (toggle_pending) is_fmem0_in <= ~is_fmem0_in;

            // [3] Issue sequencer, [7] core input timing
            in_en_1 <= issue;   in_en_2 <= in_en_1;   in_en_q <= in_en_2;
            is_zero_1 <= issue && mac_enable && in_pad;
            is_zero_2 <= is_zero_1;                    is_zero <= is_zero_2;
            // [8] counters / bases load their next-state values
            r_kx <= kx_n; r_ky <= ky_n; r_ic <= ic_n; r_ox <= ox_n; r_oy <= oy_n;
            ch_base <= ch_base_n; oys_w <= oys_w_n; ky_w <= ky_w_n;
            // [8] read address pipeline (see [8] Feature read address pipeline)
            p_ch    <= ch_base;
            p_rowix <= row_w + {{(AW-10){ix[9]}}, ix};
            p_pad   <= in_pad;
            p_lin   <= r_lin[AW-1:0];
            feat_addr_q <= !mac_enable ? p_lin : (p_pad ? p_ch : p_ch + p_rowix);
            k_addr1 <= kern_addr; k_addr2 <= k_addr1;
            o_addr1 <= out_index; o_addr2 <= o_addr1;
            b_addr1 <= r_oc;      b_addr2 <= b_addr1;
            if (cstate != RUN) begin
                r_oc <= 0;
                r_lin <= 0; issue_done <= 0;
                k_base <= 0; k_off <= 0; o_lin <= 0;
            end else if (issue) begin
                if (all_end) issue_done <= 1'b1;
                if (!mac_enable) begin
                    r_lin <= r_lin + 1;
                end else begin
                    k_off <= tap_end ? {AW{1'b0}} : k_off + 1'b1;
                end
                if (mac_enable && pix_end) begin
                    o_lin <= all_end ? {AW{1'b0}} : o_lin + 1'b1;
                    if (c_ox && c_oy) begin
                        r_oc   <= c_oc ? 6'd0 : r_oc + 1;
                        k_base <= c_oc ? {AW{1'b0}} : k_base + c_tap;
                    end
                end
            end

            // [6] Output stream stages
            if (cstate != OUTPUT) begin
                out_stage <= 2'd0; out_ptr <= '0;
            end else begin
                if (out_stage != 2'd2) out_stage <= out_stage + 2'd1;
                if (out_load) out_ptr <= out_ptr + 1'b1;
            end

            // [5] Counters: 0 outside own state, +1 per handshake / issue / out_enable
            cnt_feature    <= cstate != IN_FEATURE ? 0 : cnt_feature + (hk_feature ? 1 : 0);
            cnt_kernel     <= cstate != IN_KERNEL  ? 0 : cnt_kernel  + (hk_kernel  ? 1 : 0);
            cnt_bias       <= cstate != IN_BIAS    ? 0 : cnt_bias    + (hk_bias    ? 1 : 0);
            cnt_dma_output <= cstate != OUTPUT     ? 0 : cnt_dma_output + (hk_output ? 1 : 0);
            cnt_run        <= cstate != RUN        ? 0 : cnt_run + (issue ? 1 : 0);
            cnt_output     <= cstate != RUN        ? 0 : cnt_output + (out_enable ? 1 : 0);
        end
    end
endmodule
