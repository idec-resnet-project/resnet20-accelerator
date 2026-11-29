module priority_encoder #(
    parameter int unsigned IN_BITWIDTH  = 24,
    parameter int unsigned OUT_BITWIDTH = $clog2(IN_BITWIDTH)
)(
    input  wire                    clk,
    input  wire                    nrst,
    input  wire [0:IN_BITWIDTH-1]   in_data,
    output reg  [OUT_BITWIDTH-1:0] MSB_index
);

localparam int unsigned PAD = 2 ** $clog2(IN_BITWIDTH);

wire [2*PAD-1:1] hit;
wire [OUT_BITWIDTH-1:0] index [1:2*PAD-1];

// Leaf nodes
for (genvar i=0; i<PAD; i++) begin : GEN_LEAF
    if (i < IN_BITWIDTH) begin
        assign hit[PAD+i]   = in_data[i];
        assign index[PAD+i] = OUT_BITWIDTH'(i);
    end else begin
        assign hit[PAD+i]   = 1'b0;
        assign index[PAD+i] = '0;
    end
end

// Priority tree
for (genvar i=1; i<PAD; i++) begin : GEN_TREE
    assign hit[i] = hit[2*i] | hit[2*i+1];

    assign index[i] = hit[2*i]
                    ? index[2*i]
                    : index[2*i+1];
end

always @(posedge clk or negedge nrst) begin
    if (!nrst)
        MSB_index <= '0;
    else
        MSB_index <= hit[1] ? index[1] : '0;
end

endmodule