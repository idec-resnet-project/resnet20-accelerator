set work [file dirname [file normalize [info script]]]
set job [lindex $argv 0]
if {$job ni {ooc ps} || [version -short] ne {2025.1}} {error "Expected Vivado 2025.1 and job ps/ooc"}
set root $work/src
set board $root/fpga/zedboard
set proj $work/[expr {$job eq "ps" ? "p" : "o"}]
if {[file exists $proj]} {error "Refusing to overwrite $proj"}
set_param general.maxThreads 4
set_param board.repoPaths [list $board/boards]
create_project $job $proj -part xc7z020clg484-1
set f [open $root/rtl/profile.f]; set sources {}; foreach rel [split [read $f] \n] {set rel [string trim $rel]; if {$rel eq {} || [string match {#*} $rel]} continue; lappend sources $root/$rel}; close $f
if {[llength $sources] == 0 || [llength [lsort -unique $sources]] != [llength $sources]} {error {Empty or duplicate RTL profile}}
add_files -norecurse $sources; set_property FILE_TYPE SystemVerilog [get_files $sources]
if {$job eq "ps"} {
    if {[file exists $work/seed.sha256]} {
        set_property BOARD_PART digilentinc.com:zed:part0:1.1 [current_project]
        add_files -norecurse $board/fabric.v
        add_files -fileset constrs_1 -norecurse $board/master.xdc
        foreach cat {ps.srcs ps.gen} {set rel $cat/sources_1/bd; file mkdir $proj/$rel; file copy $work/seed/$rel/sys $proj/$rel/sys}
        set bd $proj/ps.srcs/sources_1/bd/sys/sys.bd
        add_files -norecurse $bd
        add_files -norecurse $proj/ps.gen/sources_1/bd/sys/hdl/sys_wrapper.v
        set_property top sys_wrapper [get_filesets sources_1]
        update_compile_order -fileset sources_1
        set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
    } else {error {Verified board seed required; no regeneration or fallback}}
} else {
    add_files -fileset constrs_1 -norecurse $board/ooc_100mhz.xdc
    set_property top axi_bottleneck [get_filesets sources_1]
    set_property -dict [list {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} {-mode out_of_context}] [get_runs synth_1]
    update_compile_order -fileset sources_1
}
launch_runs synth_1 -jobs 2; wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne {100%}} {error "Synthesis failed"}
source $work/implement.tcl
