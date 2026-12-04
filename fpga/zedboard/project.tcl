set board [file dirname [file normalize [info script]]]
set root [file normalize $board/../..]
if {$argc ni {1 2} || [lindex $argv 0] ni {ooc ps} || ($argc == 2 && [lindex $argv 1] ne "build")} {error "Usage: -tclargs ooc|ps ?build?"}
set job [lindex $argv 0]; set build [expr {$argc == 2}]
set proj $board/_gen/$job
if {[llength [get_projects -quiet]] || [file exists $proj]} {error "Refusing to replace an open project or existing $proj"}
set f [open $root/rtl/profile.f]; set inputs [split [read $f] \n]; close $f
set sources {}
foreach line $inputs {
    set rel [string trim $line]; if {$rel eq {} || [string index $rel 0] eq "#"} continue
    if {![regexp {^rtl/([A-Za-z0-9_]+/)*[A-Za-z0-9_]+\.(v|sv)$} $rel] || ![file isfile $root/$rel]} {error "Invalid rtl/profile.f entry: $rel"}
    lappend sources $root/$rel
}
if {![llength $sources]} {error "Empty rtl/profile.f"}
set_param board.repoPaths [list $board/boards]
create_project $job $proj -part xc7z020clg484-1
add_files -norecurse $sources; set_property FILE_TYPE SystemVerilog [get_files $sources]
if {$job eq "ooc"} {
    add_files -fileset constrs_1 -norecurse $board/ooc_100mhz.xdc
    set_property top axi_bottleneck [get_filesets sources_1]
    set_property -dict [list {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} {-mode out_of_context}] [get_runs synth_1]
    update_compile_order -fileset sources_1
    if {$build} {
        launch_runs synth_1 -jobs 2; wait_on_run synth_1
        if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Synthesis failed"}
        foreach run {impl_1 impl_explore} {
            if {$run eq "impl_explore"} {create_run $run -parent_run synth_1 -flow [get_property FLOW [get_runs impl_1]] -strategy Performance_Explore -constrset constrs_1}
            launch_runs $run -to_step route_design -jobs 2; wait_on_run $run
            if {[get_property PROGRESS [get_runs $run]] ne "100%"} {error "$run route failed"}
            set w [get_property STATS.WNS [get_runs $run]]; set h [get_property STATS.WHS [get_runs $run]]
            if {$w ne {} && $h ne {} && $w >= 0 && $h >= 0} {
                # Positive slack does not cover a BRAM pin driven by asynchronous reset.
                current_run -implementation [get_runs $run]; open_run $run
                file mkdir $proj/reports
                report_drc -checks {REQP-1839 REQP-1840} -file $proj/reports/drc_bram_async.rpt
                set f [open $proj/reports/drc_bram_async.rpt]; set fail [regexp {REQP-18(39|40)#} [read $f]]; close $f
                if {$fail} {error "OOC BRAM asynchronous control DRC failed"}
                report_utilization -file $proj/reports/utilization.rpt
                break
            }
            if {$run eq "impl_explore"} {error "No OOC route met timing (WNS=$w, WHS=$h)"}
        }
    }
} else {source $board/ps.tcl}
puts "READY: $proj/$job.xpr"
close_project


