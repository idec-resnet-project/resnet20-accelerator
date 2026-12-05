set root C:/work/SingleMAC-R9_A
set proj C:/work/r9-qa/ooc50/proj
set out C:/work/r9-qa/ooc50/reports
create_project ooc50 $proj -part xc7z020clg484-1
set f [open $root/rtl/profile.f]; set srcs {}; foreach l [split [read $f] \n] {set l [string trim $l]; if {$l ne {}} {lappend srcs $root/$l}}; close $f
add_files -norecurse $srcs; set_property FILE_TYPE SystemVerilog [get_files $srcs]
add_files -fileset constrs_1 -norecurse C:/work/r9-qa/ooc50/ooc_50mhz.xdc
set_property top axi_bottleneck [get_filesets sources_1]
set_property -dict [list {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} {-mode out_of_context}] [get_runs synth_1]
update_compile_order -fileset sources_1
launch_runs synth_1 -jobs 4; wait_on_run synth_1
launch_runs impl_1 -to_step route_design -jobs 4; wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {error "impl failed"}
open_run impl_1; file mkdir $out
report_timing_summary -file $out/timing_summary.rpt
report_utilization -file $out/utilization.rpt
report_utilization -hierarchical -file $out/utilization_hier.rpt
report_route_status -file $out/route.rpt
puts "OOC50 WNS=[get_property STATS.WNS [get_runs impl_1]] TNS=[get_property STATS.TNS [get_runs impl_1]] WHS=[get_property STATS.WHS [get_runs impl_1]]"
close_project
