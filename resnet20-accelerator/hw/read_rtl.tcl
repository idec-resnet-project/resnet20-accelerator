read_verilog    -sv    resnet20-accelerator/rtl/compute/top_bottleneck.sv
read_verilog    -sv    resnet20-accelerator/rtl/compute/controller.sv
read_verilog    -sv    resnet20-accelerator/rtl/compute/axi_lite_reg.sv
read_verilog           resnet20-accelerator/rtl/compute/buffer.v
read_verilog           resnet20-accelerator/rtl/compute/axi_bottleneck.v
read_verilog           resnet20-accelerator/rtl/core_lhs/core_wrapper.v
read_verilog           resnet20-accelerator/rtl/core_lhs/conv_top_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/conv_valid_dcd.v
read_verilog           resnet20-accelerator/rtl/core_lhs/mac_packed_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/mac_v3_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/post_mac_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/mux_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/residual_data_capture.v
read_verilog           resnet20-accelerator/rtl/core_lhs/residual_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/residual_packed_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/ReLU_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/ReLU_packed_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/pooling_unit_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/pooling_packed_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/maxpool_lhs.v
read_verilog           resnet20-accelerator/rtl/core_lhs/avgpool_lhs.v