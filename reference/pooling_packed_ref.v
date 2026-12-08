//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/11/10 12:54:19
// Design Name: 
// Module Name: pooling_packed_ref
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

`timescale 1ns / 1ps

module pooling_packed_ref #(
    parameter integer WORD_W = 16,          
    parameter integer ACC_W = WORD_W*2+1, 
    parameter integer MAX_ITER_CNT = 16,
    parameter integer AVG_ITER_CNT = 16
)(
    input wire                          clk, 
    input wire                          rst_n,
    input wire                          enable_avg,                      
    input wire                          enable_max,
    input wire                          valid_in,
    input wire [MAX_ITER_CNT-1:0]       max_iter,  
    input wire [AVG_ITER_CNT-1:0]       avg_iter,       
                                            

    input wire signed [WORD_W-1:0]  data_in, 
    

    output reg                     valid_out,                   
    output reg signed [WORD_W-1:0] data_out
    );

    wire                        valid_out_wire;
    wire    signed [WORD_W-1:0] data_out_wire;
    wire    signed [WORD_W-1:0] data_out_pool;
    always @ (posedge clk or negedge rst_n)
    begin
        if(!rst_n)
        begin
            valid_out   <= 0;
            data_out    <= 0;
        end
        
        else
        begin
            valid_out   <= valid_out_wire;
            data_out    <= data_out_wire;
        end
    end

    pooling_unit_ref 
    #(
        .WORD_W(WORD_W),
        .ACC_W(ACC_W),
        .MAX_ITER_CNT(MAX_ITER_CNT),
        .AVG_ITER_CNT(AVG_ITER_CNT)
    ) uut_pooling_unit
    (
        .clk(clk),
        .rst_n(rst_n),
        .valid_in(valid_in),
        .enable_avg(enable_avg),
        .enable_max(enable_max),
        .max_iter(max_iter),
        .avg_iter(avg_iter),
        .data_in(data_in),
        .valid_out(valid_out_wire),
        .data_out(data_out_pool)
    );

    mux_ref #(
        .WORD_W(WORD_W)
    ) uut_mux    
    (
        .data_x(data_in),
        .data_y(data_out_pool),    
        .enable(valid_out_wire),   
        .data_out(data_out_wire)  
    );

    endmodule