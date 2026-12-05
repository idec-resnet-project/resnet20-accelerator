set root [file dirname [file dirname [file normalize [info script]]]]
set hw_dir [file join $root resnet20-accelerator hw]
set workspace_dir [file join $hw_dir vitis]
set xsa_path [file join $hw_dir block_design.xsa]
set app_dir [file join $workspace_dir application]
set src_dir [file join $app_dir src]
set model_dir [file join $src_dir model]

setws $workspace_dir
platform active platform
platform config -updatehw $xsa_path
platform clean
platform generate

app config -name application build-config debug
app clean -name application
app build -name application

# Use the same weight binary and DDR address as the application.
set header [open [file join $src_dir configure.h] r]
set config_text [read $header]
close $header
if {![regexp -line {^[ \t]*#define[ \t]+RESNET20_WEIGHT_DDR_ADDR[ \t]+(0x[0-9a-fA-F]+)} $config_text -> weight_addr]} {
    error "Missing RESNET20_WEIGHT_DDR_ADDR in configure.h"
}
set header [open [file join $model_dir resnet20.h] r]
set model_text [read $header]
close $header
if {![regexp -line {^[ \t]*#define[ \t]+WEIGHT_FILE[ \t]+"([^"]+)"} $model_text -> weight_file]} {
    error "Missing WEIGHT_FILE in resnet20.h"
}

set fsbl [file join $workspace_dir platform export platform sw platform boot fsbl.elf]
set bitstream [file join $hw_dir block_design.bit]
set app_elf [file join $app_dir Debug application.elf]
set weights [file join $model_dir $weight_file]
foreach path [list $fsbl $bitstream $app_elf $weights] {
    if {![file isfile $path]} { error "Missing boot partition: $path" }
}

file mkdir [file join $hw_dir log]
set bif [file join $hw_dir log vitis_boot.bif]
set fd [open $bif w]
puts $fd "the_ROM_image:\n{"
puts $fd [format {  [bootloader] "%s"} $fsbl]
puts $fd [format {  "%s"} $bitstream]
puts $fd [format {  "%s"} $app_elf]
puts $fd [format {  [load=%s] "%s"} $weight_addr $weights]
puts $fd "}"
close $fd

set image [file join $hw_dir BOOT.BIN]
exec bootgen -arch zynq -image $bif -o $image -w on >@ stdout 2>@ stderr
puts "Created $image"
