add_files -norecurse -fileset sources_1 [list \
    resnet20-accelerator/rtl/compute/controller_fsm.svh \
    resnet20-accelerator/rtl/compute/controller_counter.svh \
    resnet20-accelerator/rtl/compute/controller_configure.svh \
    resnet20-accelerator/rtl/compute/controller_core.svh \
    resnet20-accelerator/rtl/compute/controller_axi.svh]

read_verilog    -sv    resnet20-accelerator/rtl/compute/top_bottleneck.sv
read_verilog    -sv    resnet20-accelerator/rtl/compute/controller.sv
read_verilog    -sv    resnet20-accelerator/rtl/compute/axi_lite_reg.sv
read_verilog           resnet20-accelerator/rtl/compute/buffer.v
read_verilog           resnet20-accelerator/rtl/compute/axi_bottleneck.v
read_verilog           resnet20-accelerator/tb/libs/rtl/mac.v
read_verilog           resnet20-accelerator/tb/libs/rtl/residual.v
read_verilog           resnet20-accelerator/tb/libs/rtl/relu.v
read_verilog           resnet20-accelerator/tb/libs/rtl/pooling.v
read_verilog           resnet20-accelerator/tb/libs/rtl/general_average_pooling.v
read_verilog           resnet20-accelerator/tb/libs/rtl/core.v