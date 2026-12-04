################################
# Init
################################
set root [file dirname [file dirname [file normalize [info script]]]]
set hw_dir [file join $root hw]
set workspace_dir [file join $hw_dir vitis]
set app_dir [file join $workspace_dir application]
set src_dir [file join $app_dir src]
set model_dir [file join $src_dir model]

set header [open [file join $src_dir configure.h] r]
set config_text [read $header]
close $header
regexp -line {^[ \t]*#define[ \t]+RESNET20_WEIGHT_DDR_ADDR[ \t]+(0x[0-9a-fA-F]+)} $config_text -> weight_addr

set header [open [file join $model_dir resnet20.h] r]
set model_text [read $header]
close $header
regexp -line {^[ \t]*#define[ \t]+WEIGHT_FILE[ \t]+"([^"]+)"} $model_text -> weight_file

################################
# Build and initialize the target
################################
setws $workspace_dir
app config -name application build-config debug
app build -name application

connect
targets -set -nocase -filter {name =~ "*Cortex-A9*#0"}
rst -system
fpga -file [file join $hw_dir block_design.bit]

targets -set -filter {name =~ "APU"}
loadhw -hw [file join $hw_dir block_design.xsa]
source [file join $app_dir _ide psinit ps7_init.tcl]
ps7_init
ps7_post_config

################################
# Download the application and weights
################################
targets -set -nocase -filter {name =~ "*Cortex-A9*#0"}
dow [file join $app_dir Debug application.elf]
dow -data [file join $model_dir $weight_file] $weight_addr
con
