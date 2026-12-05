source $work/gate.tcl
# One normal project strategy, at most one timing-only retry, same synth checkpoint and constraints.
foreach run {impl_1 retry} {
    if {$run eq "retry"} {
        create_run retry -parent_run synth_1 -flow [get_property FLOW [get_runs impl_1]] -strategy Performance_ExtraTimingOpt -constrset constrs_1
        set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true [get_runs retry]
        set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore [get_runs retry]
    }
    set after [expr {[get_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED [get_runs $run]] ? "phys_opt_design (Post-Route)" : "route_design"}]
    launch_runs $run -to_step $after -jobs 2; wait_on_run $run
    if {[get_property PROGRESS [get_runs $run]] ne {100%}} {error "$run failed: [get_property STATUS [get_runs $run]]"}
    current_run -implementation [get_runs $run]; open_run $run
    set dir $proj/$run; file mkdir $dir
    set good [gate $job $dir $run]
    if {!$good} {close_design; if {$run eq "retry"} {error "Timing failed on both bounded attempts"}; continue}
    if {$job eq "ps"} {
        set bit [get_property DIRECTORY [get_runs $run]]/sys_wrapper.bit
        write_bitstream $bit
        file copy $bit $dir/R8_2-ZedBoard-100MHz.bit
        if {[file size $bit] < 1000000} {error "Invalid bit size"}
        write_hw_platform -fixed -include_bit -file $dir/R8_2-ZedBoard-100MHz.xsa
    }
    set f [open $proj/PASS.txt w]; puts $f "PASS job=$job reporting=$dir run=$run"; close $f
    puts "SIGNOFF PASS job=$job reporting=$dir"; break
}
close_project

