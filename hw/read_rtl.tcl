add_files -norecurse -fileset sources_1 [list \
    rtl/compute/controller_fsm.svh \
    rtl/compute/controller_counter.svh \
    rtl/compute/controller_configure.svh \
    rtl/compute/controller_core.svh \
    rtl/compute/controller_axi.svh]

read_verilog    -sv    rtl/compute/top_bottleneck.sv
read_verilog    -sv    rtl/compute/controller.sv
read_verilog    -sv    rtl/compute/axi_lite_reg.sv
read_verilog           rtl/compute/buffer.v
read_verilog           rtl/compute/axi_bottleneck.v
read_verilog           tb/libs/rtl/mac.v
read_verilog           tb/libs/rtl/residual.v
read_verilog           tb/libs/rtl/relu.v
read_verilog           tb/libs/rtl/pooling.v
read_verilog           tb/libs/rtl/general_average_pooling.v
read_verilog           tb/libs/rtl/core.v
