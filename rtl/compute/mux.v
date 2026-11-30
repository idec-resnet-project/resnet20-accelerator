`timescale 1ns / 1ps

module mux

#(
parameter integer WORD_W = 16
)
(
       
    input  wire [WORD_W-1:0] data_x,
    input  wire [WORD_W-1:0] data_y,
    input  wire              enable,
    output wire [WORD_W-1:0] data_out
    );
    
    assign data_out = (enable) ? data_y : data_x;
    
endmodule