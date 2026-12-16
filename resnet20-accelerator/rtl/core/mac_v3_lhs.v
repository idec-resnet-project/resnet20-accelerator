`timescale 1ns / 1ps

module mac_v3
#(
// Hyunkeon (2026.12.16)
    parameter integer WORD_W     = 16,
    parameter integer ACC_W      = WORD_W*2+1,
    parameter integer ITER_CNT   = 5,
    parameter integer Q_SCALE    = 10,
    parameter integer PARALLEL_N = 1
/* Origin : Jihye (2026.12.14)
    parameter integer WORD_W   = 16,
    parameter integer ACC_W    = WORD_W*2+1,
    parameter integer ITER_CNT = 5,
    parameter integer Q_SCALE  = 10
*/
// end Hyunkeon
)
(
// Hyunkeon (2026.12.16)
    input  wire                              clk,
    input  wire                              rst_n,
    input  wire                              enable,
    input  wire                              valid_in,
    input  wire [ITER_CNT-1:0]               iter,
    input  wire [PARALLEL_N*WORD_W-1:0]       fmap_in,
    input  wire [PARALLEL_N*WORD_W-1:0]       weight_in,
    input  wire signed [WORD_W-1:0]           bias_in,
/* Origin : Jihye (2026.12.14)
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         enable,
    input  wire                         valid_in,
    input  wire        [ITER_CNT-1:0]   iter,
    input  wire signed [WORD_W-1:0]     fmap_in,
    input  wire signed [WORD_W-1:0]     weight_in,
    input  wire signed [WORD_W-1:0]     bias_in,
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
    output wire                              proc,
    output reg                               valid_out,
    output reg  signed [ACC_W:0]             data_out
/* Origin : Jihye (2026.12.14)
    output reg                          proc,
    output reg                          valid_out,
    output reg  signed [ACC_W:0]        data_out
*/
// end Hyunkeon
);

// Hyunkeon (2026.12.16)
    localparam integer PROD_W = 2 * WORD_W;
    localparam integer SUM_W  = PROD_W + $clog2(PARALLEL_N);
    localparam integer LEAVES = 1 << $clog2(PARALLEL_N);
    localparam integer MID_NODES = LEAVES / 4;

    reg [ITER_CNT-1:0] tap_rem;
    reg                product_valid;
    reg                product_first;
    reg                product_last;
    reg signed [ACC_W:0] bias_q;
    reg [1:0] sum_valid, sum_first, sum_last;
    reg signed [ACC_W:0] sum_bias [0:1];
    reg signed [SUM_W-1:0] sum_q;
    reg signed [ACC_W:0] acc;

    wire accept    = enable && valid_in;
    wire first_tap = (tap_rem == 0);
    wire last_tap  = first_tap ? (iter <= 1) : (tap_rem == 1);
    wire signed [ACC_W:0] bias_ext = bias_in;
    wire signed [SUM_W-1:0] tap_sum [1:2*LEAVES-1];
    wire signed [ACC_W:0] sum_ext = sum_q;
    wire signed [ACC_W:0] acc_next = (sum_first[1] ? sum_bias[1] : acc) + sum_ext;

    assign proc = (tap_rem != 0) || product_valid || (|sum_valid);

    // Register the signed products and sum them in a balanced tree.
    genvar i;
    generate
        for (i = 0; i < LEAVES; i = i + 1) begin : g_product
            if (i < PARALLEL_N) begin : g_tap
                wire signed [WORD_W-1:0] fmap   = fmap_in[i*WORD_W +: WORD_W];
                wire signed [WORD_W-1:0] weight = weight_in[i*WORD_W +: WORD_W];
                reg signed [PROD_W-1:0] product;
/* Origin : Jihye (2026.12.14)
    reg signed [WORD_W-1:0]    fmap;
    reg signed [WORD_W-1:0]    weight;
    //reg signed [WORD_W-1:0]    bias;
    reg signed [WORD_W*2-1:0]  multi;
    reg signed [ACC_W:0]       acc;
    reg        [ITER_CNT-1:0]  iter_cnt;
    reg        [ITER_CNT-1:0]  iter_reg;
    reg                        iter_load;
    //reg                        proc;

    always @(posedge clk)
        begin
            if (!rst_n)
                begin
                    iter_cnt  <= {ITER_CNT{1'b0}};
                    iter_reg  <= {ITER_CNT{1'b0}};
                    proc      <= 1'b0;
                    valid_out <= 1'b0;
                    iter_load <= 1'b0;
                end
            else
                begin
                    if (enable && valid_in)
                        begin
                            iter_reg  <= iter;
                            iter_cnt  <= {{(ITER_CNT-1){1'b0}}, 1'b1};
                            proc      <= 1'b1;
                            valid_out <= 1'b0;
                        end
                    if (proc)
                        begin
                            if (iter_cnt <= iter_reg+1)
                                begin
                                    iter_cnt  <= iter_cnt + 1'b1;
                                    valid_out <= 1'b0;
                                end
                            else
                                begin
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
                always @(posedge clk) begin
                    if (!rst_n)
                        product <= '0;
                    else if (accept)
                        product <= fmap * weight;
/* Origin : Jihye (2026.12.14)
                                    iter_cnt  <= {ITER_CNT{1'b0}};
                                    proc      <= 1'b0;
                                    valid_out <= 1'b1;
                                end
                        end
                    else
                        begin
                            valid_out <= 1'b0;
                        end
*/
// end Hyunkeon
                end
// Hyunkeon (2026.12.16)
// Deleted
/* Origin : Jihye (2026.12.14)
        end
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
                assign tap_sum[LEAVES+i] = product;
            end else begin : g_unused
                assign tap_sum[LEAVES+i] = '0;
            end
        end
        for (i = 1; i < LEAVES; i = i + 1) begin : g_sum
            if (MID_NODES > 1 && i >= MID_NODES && i < 2*MID_NODES) begin : g_pipeline
                reg signed [SUM_W-1:0] partial_sum;
                always @(posedge clk)
                    partial_sum <= tap_sum[2*i] + tap_sum[2*i+1];
                assign tap_sum[i] = partial_sum;
            end else begin : g_comb
                assign tap_sum[i] = tap_sum[2*i] + tap_sum[2*i+1];
            end
        end
        if (MID_NODES > 1) begin : g_sum_root
            always @(posedge clk)
                sum_q <= tap_sum[1];
        end else begin : g_short_tree
            reg signed [SUM_W-1:0] partial_sum;
            always @(posedge clk) begin
                partial_sum <= tap_sum[1];
                sum_q <= partial_sum;
/* Origin : Jihye (2026.12.14)
    always @(posedge clk)
    begin
        if (!rst_n)
            begin
                fmap     <= {WORD_W{1'b0}};
                weight   <= {WORD_W{1'b0}};
                multi    <= {(WORD_W*2){1'b0}};
                acc      <= {(ACC_W+1){1'b0}};
                //bias     <= {WORD_W{1'b0}};
                data_out <= {(ACC_W+1){1'b0}};
*/
// end Hyunkeon
            end
// Hyunkeon (2026.12.16)
        end
    endgenerate
// end Hyunkeon

// Hyunkeon (2026.12.16)
    always @(posedge clk) begin
        if (!rst_n)
            sum_valid <= '0;
// end Hyunkeon
        else
// Hyunkeon (2026.12.16)
            sum_valid <= {sum_valid[0], product_valid};

        sum_first <= {sum_first[0], product_first};
        sum_last  <= {sum_last[0], product_last};
        sum_bias[0] <= bias_q;
        sum_bias[1] <= sum_bias[0];
    end
/* Origin : Jihye (2026.12.14)
            begin
                if (enable && valid_in)
                    begin
                        //bias     <= bias_in;
                        fmap     <= fmap_in;
                        weight   <= weight_in;
                        multi    <= $signed(fmap) * $signed(weight);
                        acc      <= {{(ACC_W+1-WORD_W-Q_SCALE){bias_in[WORD_W-1]}}, bias_in, {Q_SCALE{1'b0}}}; //acc + multi;
                        data_out <= {(ACC_W+1){1'b0}};
                    end
                if (proc)
                    begin
                        if (iter_cnt <= iter_reg+1)
                            begin
                                fmap   <= fmap_in;
                                weight <= weight_in;
                                multi  <= $signed(fmap) * $signed(weight);
                                acc    <= acc + multi;
                            end
*/
// end Hyunkeon

// Hyunkeon (2026.12.16)
    // One accepted input contributes one channel to the output pixel.
    always @(posedge clk) begin
        if (!rst_n) begin
            tap_rem       <= '0;
            product_valid <= 1'b0;
            product_first <= 1'b0;
            product_last  <= 1'b0;
            bias_q        <= '0;
        end else begin
            product_valid <= accept;
            if (!enable)
                tap_rem <= '0;
            else if (accept) begin
                if (last_tap)
                    tap_rem <= '0;
                else if (first_tap)
                    tap_rem <= iter - 1'b1;
/* Origin : Jihye (2026.12.14)
                        else
                            begin
                                data_out <= acc;
                                acc      <= multi + bias_in;
                                multi    <= $signed(fmap) * $signed(weight);
                                fmap     <= fmap_in;
                                weight   <= weight_in;
                            end
                    end
*/
// end Hyunkeon
                else
                    // Hyunkeon (2026.12.16)
                    tap_rem <= tap_rem - 1'b1;
                    /* Origin : Jihye (2026.12.14)
                    begin
                        data_out <= {(ACC_W+1){1'b0}};
                        //fmap     <= 0;//fmap_in;
                        //weight   <= 0;//weight_in;
                        multi    <= {(WORD_W*2){1'b0}};
                        acc      <= {(ACC_W+1){1'b0}};
                    end
                    */
                    // end Hyunkeon

// Hyunkeon (2026.12.16)
                product_first <= first_tap;
                product_last  <= last_tap;
                if (first_tap)
                    bias_q <= bias_ext <<< Q_SCALE;
// end Hyunkeon
            end
// Hyunkeon (2026.12.16)
        end
    end

    // Include the last channel before handing the full sum to post_mac.
    always @(posedge clk) begin
        if (!rst_n) begin
            acc       <= '0;
            data_out  <= '0;
            valid_out <= 1'b0;
        end else begin
            valid_out <= sum_valid[1] && sum_last[1];
            if (sum_valid[1]) begin
                acc <= acc_next;
                if (sum_last[1])
                    data_out <= acc_next;
            end
        end
// end Hyunkeon
    end

// Hyunkeon (2026.12.16)
endmodule
/* Origin : Jihye (2026.12.14)
endmodule
*/
// end Hyunkeon
