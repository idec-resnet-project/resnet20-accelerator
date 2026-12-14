# Batch OOC synthesis + place & route at 100 MHz (10 ns) for axi_bottleneck (controller v0.7 posedge, core_lhs).
# Run from the repository root:
#   vivado -mode batch -source run_ooc_100.tcl -log ooc_100/vivado.log -journal ooc_100/vivado.jou
# Reports are written to ooc_100/.

set part   xc7z020clg484-1
set outdir ooc_100
file mkdir $outdir

# clock-only constraints (no package pins in OOC)
set fh [open $outdir/clk.xdc w]
puts $fh {create_clock -name clk -period 10.000 [get_ports s_axi_aclk]}
puts $fh {set_property HD.CLK_SRC BUFGCTRL_X0Y0 [get_ports s_axi_aclk]}
close $fh

set_part $part
read_verilog -sv [list \
    rtl/compute/axi_lite_reg.v \
    rtl/compute/buffer.v \
    rtl/compute/controller.sv \
    rtl/compute/top_bottleneck.sv \
    rtl/compute/axi_bottleneck.sv ]
read_verilog -sv [glob rtl/core_lhs/*.v]
read_xdc -mode out_of_context $outdir/clk.xdc

synth_design -top axi_bottleneck -part $part -mode out_of_context \
    -generic BRAM_FEATRE_CAPACITY=14 \
    -generic BRAM_KERNEL_CAPACITY=16 \
    -generic BRAM_BIAS_CAPACITY=6 \
    -generic ADDR_BITWIDTH=6

report_utilization    -file $outdir/util_synth.rpt
report_timing_summary -file $outdir/timing_synth.rpt

opt_design
place_design
route_design

report_utilization                -file $outdir/util.rpt
report_utilization -hierarchical  -file $outdir/util_hier.rpt
report_timing_summary             -file $outdir/timing.rpt
report_timing -max_paths 200 -nworst 1 -unique_pins -file $outdir/paths200.rpt
write_checkpoint -force $outdir/post_route.dcp

puts "DONE: reports in $outdir"
