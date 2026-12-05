################################
# Init
################################
# design
set bd_name block_design

# path
set board_xml [file normalize [lindex $argv 0]]
set_param board.repoPaths [list [file dirname $board_xml]]
set root [file dirname [file dirname [file normalize [info script]]]]
set bd_dir [file join $root resnet20-accelerator hw]
set bd_file [file join $bd_dir $bd_name ${bd_name}.bd]

# fpga
set board [get_board_parts -filter [format {FILE_NAME == "%s"} $board_xml]]
set part [get_property PART_NAME $board]

################################
# make project
################################
create_project -in_memory -part $part
set_property BOARD_PART $board [current_project]
set_property SOURCE_MGMT_MODE All [current_project]
source [file join $bd_dir read_rtl.tcl]
update_compile_order -fileset sources_1


################################
# make block design
################################
if {[file isfile $bd_file]} {
    add_files $bd_file
    open_bd_design $bd_file
} else {
    create_bd_design -dir $bd_dir $bd_name
    save_bd_design
}

