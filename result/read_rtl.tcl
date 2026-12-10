# Bottleneck / Controller
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\axi_bottleneck.v}
read_verilog -sv     {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\axi_lite_reg.sv}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\buffer.v}
read_verilog -sv     {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\controller.sv}
read_verilog -sv     {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\top_bottleneck.sv}

# Core
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\core.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\general_average_pooling.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\mac.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\pooling.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\relu.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\residual.v}