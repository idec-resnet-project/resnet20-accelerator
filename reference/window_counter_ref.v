`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: window_counter_ref
// Description: Counts the valid inputs of one window.
//              iter is read only at the first input of a window (iter_last_reg
//              keeps iter-1), so iter may change while a window is running.
//              iter = 0 : the window is one input whose product is not used
//                         (is_zero = 1) -> output = bias
//              enable = 0 or valid_in = 0 : counter is cleared
//                         (inputs of a window are contiguous, a gap_ref drops
//                          an unfinished window, same as mac_accumulate)
// Revision 0.03 - clear on a gap_ref (valid_in = 0), same as the reference
// Revision 0.02 - iter latched at the first input, iter = 0 window
//////////////////////////////////////////////////////////////////////////////////

module window_counter_ref #(
    parameter integer ITER_W = 16
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire              enable,
    input  wire              valid_in,
    input  wire [ITER_W-1:0] iter,

    output wire              is_first,
    output wire              is_last,
    output wire              is_zero
);

    reg [ITER_W-1:0] input_count;
    reg [ITER_W-1:0] iter_last_reg;   // iter - 1 of the current window

    assign is_first = (input_count == {ITER_W{1'b0}});
    assign is_zero  = is_first && (iter == {ITER_W{1'b0}});
    assign is_last  = is_first ? (iter <= 1) : (input_count == iter_last_reg);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            input_count   <= {ITER_W{1'b0}};
            iter_last_reg <= {ITER_W{1'b0}};
        end else if(!enable || !valid_in) begin
            // a gap_ref (valid_in = 0) ends the window, same as the reference
            // mac_accumulate : an unfinished window is dropped
            input_count   <= {ITER_W{1'b0}};
        end else begin
            if(is_first) iter_last_reg <= iter - 1'b1;

            if(is_last) input_count <= {ITER_W{1'b0}};
            else        input_count <= input_count + 1'b1;
        end
    end
endmodule
