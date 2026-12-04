# Verify the saved projects, not the in-memory design that created them.
set board [file dirname [file normalize [info script]]]
set root [file normalize $board/../..]
set f [open $root/rtl/profile.f]; set lines [split [read $f] \n]; close $f
set_param board.repoPaths [list $board/boards]
foreach job {ooc ps} {
    set proj $board/_gen/$job
    open_project -read_only $proj/$job.xpr
    set rtl {}; foreach line $lines {
        set rel [string trim $line]; if {$rel eq {} || [string index $rel 0] eq "#"} continue
        set src [file normalize $root/$rel]
        if {[llength [get_files -quiet $src]] != 1 || ![file isfile $src]} {error "Missing manifest source $src"}
        lappend rtl $src
    }
    set expected [expr {$job eq "ps" ? "master.xdc" : "ooc_100mhz.xdc"}]
    set xdc [get_files -of_objects [get_filesets constrs_1]]
    if {[llength $xdc] != 1 || [file normalize $xdc] ne [file normalize $board/$expected]} {error "Unexpected constraint set: $xdc"}
    set top [get_property TOP [get_filesets sources_1]]
    if {$job eq "ps"} {
        if {$top ne "sys_wrapper" || [get_property board_part [current_project]] ne "digilentinc.com:zed:part0:1.1" || ![llength [get_files -quiet $board/fabric.v]]} {error "Wrong PS project"}
        open_bd_design [get_files sys.bd]; foreach cell {ps dma accel gp hp rst} {if {![llength [get_bd_cells -quiet $cell]]} {error "Missing BD cell: $cell"}}
    } elseif {$top ne "axi_bottleneck" || [get_property {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} [get_runs synth_1]] ne "-mode out_of_context"} {error "Wrong OOC project"}
    foreach src [get_files -of_objects [get_filesets sources_1]] {
        if {![file isfile $src] || ![string match -nocase "$root/*" [file normalize $src]]} {error "Missing/external project source: $src"}
        if {![string match -nocase "$board/*" [file normalize $src]] && [lsearch -exact $rtl [file normalize $src]] < 0} {error "Source outside the manifest: $src"}
    }
    puts "PASS_XPR job=$job top=$top manifest=[llength $rtl] xdc=$xdc root=$root"
    close_project
}
