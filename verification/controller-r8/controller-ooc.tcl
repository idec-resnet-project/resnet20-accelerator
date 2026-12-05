set root [file normalize [lindex $argv 0]]
read_verilog -sv [file join $root rtl compute controller.sv]
synth_design -top controller -part xc7z020clg484-1 -mode out_of_context
report_utilization -file controller-ooc-utilization.rpt
puts "R8_CONTROLLER_SYNTH_PASS top=[get_property NAME [current_design]]"
exit
