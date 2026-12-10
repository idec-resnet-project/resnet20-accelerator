
# Bottleneck / Controller
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\axi_bottleneck.v}
read_verilog -sv     {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\axi_lite_reg.sv}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\buffer.v}
read_verilog -sv     {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\controller.sv}
read_verilog -sv     {C:\resnet20-accelerator\resnet20-accelerator\rtl\compute\top_bottleneck.sv}

# Core
read_verilog -sv     {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\core.sv}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\CORE_DCD.v}

read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\MAC.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\MAC_POST.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\MAC_TOP.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\MUX.v}

read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\POOL_AVG.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\POOL_EGN.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\POOL_MAX.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\POOL_TOP.v}

read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\RELU.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\RELU_TOP.v}

read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\RESIDUAL_FIFO.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\RESIDUAL_TOP.v}
read_verilog         {C:\resnet20-accelerator\resnet20-accelerator\rtl\core\RESIDUAL.v}