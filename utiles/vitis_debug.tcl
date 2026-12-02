setws {C:/path/to/vitis_workspace}
app build -name resnet20_app

connect
targets -set -nocase -filter {name =~ "*Cortex-A9*#0"}
rst -system
fpga -file {C:/path/to/resnet20-accelerator/hw/block_design.bit}

targets -set -filter {name =~ "APU"}
loadhw {C:/path/to/block_design.xsa}
source {C:/path/to/ps7_init.tcl}
ps7_init
ps7_post_config

targets -set -nocase -filter {name =~ "*Cortex-A9*#0"}
dow {C:/path/to/vitis_workspace/resnet20_app/Debug/resnet20_app.elf}
bpadd -addr &main
con