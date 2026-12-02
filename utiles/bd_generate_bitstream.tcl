################################
# Init
################################
# path
set root [file dirname [file dirname [file normalize [info script]]]]
set board_xml [file normalize [lindex $argv 0]]

# design
set bd_name block_design
set bd_file [file join $root hw $bd_name ${bd_name}.bd]
set output_dir [file join $root hw]

# fpga
set_param board.repoPaths [list [file dirname $board_xml]]
set board [get_board_parts -filter [format {FILE_NAME == "%s"} $board_xml]]
set part [get_property PART_NAME $board]

################################
# make project
################################
create_project -in_memory -part $part
set_property BOARD_PART $board [current_project]
set_property TARGET_LANGUAGE Verilog [current_project]
set_property SOURCE_MGMT_MODE All [current_project]
set_property include_dirs [list [file join $root rtl compute]] [current_fileset]
source [file join $root hw read_rtl.tcl]

################################
# open block design
################################
read_bd $bd_file
open_bd_design $bd_file
validate_bd_design

################################
# generate output products and wrapper
################################
set bd_source [get_files $bd_file]
set_property SYNTH_CHECKPOINT_MODE None $bd_source
generate_target all $bd_source
make_wrapper -top -import -force $bd_source
update_compile_order -fileset sources_1

################################
# synthesis and implementation
################################
synth_design -top ${bd_name}_wrapper -part $part
opt_design
place_design
route_design

################################
# write bitstream
################################
file mkdir $output_dir
write_bitstream -force [file join $output_dir ${bd_name}.bit]
write_hw_platform -fixed -include_bit -force -file [file join $output_dir ${bd_name}.xsa]

################################
# report
################################
report_utilization -hierarchical -hierarchical_depth 0 -file [file join $output_dir utilization.rpt]
report_timing_summary -file [file join $output_dir timing_summary.rpt]