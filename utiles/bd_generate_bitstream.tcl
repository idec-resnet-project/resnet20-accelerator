################################
# Init
################################
# path
set root [file dirname [file dirname [file normalize [info script]]]]
set board_xml [file normalize [lindex $argv 0]]

# design
set bd_name block_design
set hw_dir [file join $root resnet20-accelerator hw]
set bd_dir [file join $hw_dir $bd_name]
set bd_file [file join $bd_dir ${bd_name}.bd]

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
source [file join $hw_dir read_rtl.tcl]

################################
# reset wrapper and open block design
################################
file delete -- [file join $bd_dir hdl ${bd_name}_wrapper.v]
read_bd $bd_file
open_bd_design $bd_file
validate_bd_design

################################
# generate output products and wrapper
################################
set bd_source [get_files $bd_file]
set_property SYNTH_CHECKPOINT_MODE None $bd_source
generate_target -force all $bd_source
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
file mkdir $hw_dir
write_bitstream -force [file join $hw_dir ${bd_name}.bit]
write_hw_platform -fixed -include_bit -force -file [file join $hw_dir ${bd_name}.xsa]

################################
# post-route reports
################################
set report_dir [file join $hw_dir report]
file mkdir $report_dir

foreach {filename command} {
    utilization.rpt       {report_utilization -hierarchical -hierarchical_depth 0}
    ram_utilization.rpt   {report_ram_utilization -include_lutram}
    timing_summary.rpt    {report_timing_summary -delay_type min_max -report_unconstrained}
    timing_paths.rpt      {report_timing -delay_type min_max -max_paths 20 -path_type full_clock_expanded}
    clock_interaction.rpt {report_clock_interaction}
    cdc.rpt               {report_cdc -details}
    route_status.rpt      {report_route_status}
    drc.rpt               {report_drc}
    methodology.rpt       {report_methodology}
    power.rpt             {report_power}
} {
    set report_path [file join $report_dir $filename]
    file delete -- $report_path
    {*}$command -file $report_path
}

puts "Vivado reports saved under $report_dir"
