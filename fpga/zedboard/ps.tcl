set_property board_part digilentinc.com:zed:part0:1.1 [current_project]
set xdc $board/master.xdc
add_files -norecurse $board/fabric.v
add_files -fileset constrs_1 -norecurse $xdc
update_compile_order -fileset sources_1
create_bd_design sys
proc ip {name type} {create_bd_cell -type ip -vlnv [lindex [lsort -dictionary [get_ipdefs xilinx.com:ip:$type:*]] end] $name}
proc ax {lhs rhs} {connect_bd_intf_net [get_bd_intf_pins $lhs] [get_bd_intf_pins $rhs]}
proc net {from args} {foreach to $args {connect_bd_net [get_bd_pins $from] [get_bd_pins $to]}}
ip ps processing_system7
set_property CONFIG.preset ZedBoard [get_bd_cells ps]
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 1 CONFIG.PCW_USE_S_AXI_HP0 1 CONFIG.PCW_EN_CLK0_PORT 0 CONFIG.PCW_USE_FABRIC_INTERRUPT 0] [get_bd_cells ps]
# PL clock = board oscillator (master.xdc), not PS FCLK. The PS AXI ports run on the same clk.
create_bd_port -dir I -type clk -freq_hz 100000000 clk
proc clknet {args} {foreach to $args {connect_bd_net [get_bd_ports clk] [get_bd_pins $to]}}
foreach intf {DDR FIXED_IO} {make_bd_intf_pins_external [get_bd_intf_pins ps/$intf]; set_property name $intf [get_bd_intf_ports ${intf}_0]}
ip rst proc_sys_reset
clknet rst/slowest_sync_clk ps/M_AXI_GP0_ACLK ps/S_AXI_HP0_ACLK
net ps/FCLK_RESET0_N rst/ext_reset_in
ip dma axi_dma
set_property -dict [list CONFIG.c_include_sg 0 CONFIG.c_sg_length_width 26 CONFIG.c_include_mm2s_dre 0 CONFIG.c_include_s2mm_dre 0 CONFIG.c_m_axi_mm2s_data_width 64 CONFIG.c_m_axi_s2mm_data_width 64 CONFIG.c_m_axis_mm2s_tdata_width 16 CONFIG.c_s_axis_s2mm_tdata_width 16] [get_bd_cells dma]
create_bd_cell -type module -reference fabric accel
ip gp smartconnect; ip hp smartconnect
set_property -dict [list CONFIG.NUM_SI 1 CONFIG.NUM_MI 2] [get_bd_cells gp]; set_property -dict [list CONFIG.NUM_SI 2 CONFIG.NUM_MI 1] [get_bd_cells hp]
ax ps/M_AXI_GP0 gp/S00_AXI; ax gp/M00_AXI dma/S_AXI_LITE; ax gp/M01_AXI accel/S_AXI
ax dma/M_AXI_MM2S hp/S00_AXI; ax dma/M_AXI_S2MM hp/S01_AXI; ax hp/M00_AXI ps/S_AXI_HP0
ax dma/M_AXIS_MM2S accel/S_AXIS; ax accel/M_AXIS dma/S_AXIS_S2MM
clknet dma/s_axi_lite_aclk dma/m_axi_mm2s_aclk dma/m_axi_s2mm_aclk accel/aclk gp/aclk hp/aclk
net rst/peripheral_aresetn dma/axi_resetn accel/aresetn gp/aresetn hp/aresetn
assign_bd_address -offset 0x40400000 -range 64K -target_address_space [get_bd_addr_spaces ps/Data] [get_bd_addr_segs dma/S_AXI_LITE/Reg]
assign_bd_address -offset 0x60000000 -range 8K -target_address_space [get_bd_addr_spaces ps/Data] [get_bd_addr_segs -of_objects [get_bd_intf_pins accel/S_AXI]]
foreach sp {Data_MM2S Data_S2MM} {assign_bd_address -offset 0 -range 512M -target_address_space [get_bd_addr_spaces dma/$sp] [get_bd_addr_segs ps/S_AXI_HP0/HP0_DDR_LOWOCM]}
validate_bd_design; save_bd_design
file mkdir $proj/reports
foreach {c name} {ps ps7 dma dma rst reset} {set f [open $proj/reports/$name.txt w]; foreach key [lsort [list_property [get_bd_cells $c]]] {if {[string match CONFIG.* $key]} {puts $f "$key=[get_property $key [get_bd_cells $c]]"}}; close $f}
set f [open $proj/reports/address_map.txt w]; foreach as [get_bd_addr_spaces] {foreach seg [get_bd_addr_segs -of_objects $as] {puts $f "$as $seg [get_property OFFSET $seg] [get_property RANGE $seg]"}}; close $f
foreach {key expect} {PCW_UIPARAM_DDR_PARTNO {MT41J128M16 HA-15E} PCW_UART1_UART1_IO {MIO 48 .. 49} PCW_DDR_RAM_HIGHADDR 0x1FFFFFFF} {set actual [get_property CONFIG.$key [get_bd_cells ps]]; if {![string equal -nocase $actual $expect]} {error "ZedBoard preset failed: $key=$actual expected $expect"}}
set bd [get_files sys.bd]; set_property synth_checkpoint_mode None $bd; generate_target all $bd; add_files -norecurse [make_wrapper -files $bd -top]; set_property top sys_wrapper [get_filesets sources_1]; update_compile_order -fileset sources_1
set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
if {!$build} {return}
launch_runs synth_1 -jobs 2; wait_on_run synth_1; if {[get_property PROGRESS [get_runs synth_1]] ne {100%}} {error "Synthesis failed"}
launch_runs impl_1 -to_step write_bitstream -jobs 2; wait_on_run impl_1; if {[get_property PROGRESS [get_runs impl_1]] ne {100%}} {error "Implementation failed"}; open_run impl_1
report_timing_summary -delay_type min_max -report_unconstrained -file $proj/reports/timing.rpt; report_utilization -file $proj/reports/utilization.rpt; report_power -file $proj/reports/power.rpt; report_route_status -file $proj/reports/route.rpt; report_drc -file $proj/reports/drc.rpt; check_timing -verbose -file $proj/reports/check_timing.rpt
# No register with an asynchronous reset may drive a BRAM address/control pin (REQP-1839/1840).
report_drc -checks {REQP-1839 REQP-1840} -file $proj/reports/drc_bram_async.rpt; set f [open $proj/reports/drc_bram_async.rpt]; set nb [regexp -all {REQP-18(39|40)#} [read $f]]; close $f; if {$nb} {error "BRAM async-control DRC still present: $nb"}
set ck [get_clocks]; set pin [get_property PACKAGE_PIN [get_ports clk]]; set per [get_property PERIOD [get_clocks clk]]; if {[lsearch -exact $ck clk] < 0 || $pin ne {Y9} || $per != 10.0} {error "Clock is not the board XDC clock: clocks=$ck pin=$pin period=$per"}; set f [open $proj/reports/clock.txt w]; puts $f "clocks=$ck port=clk PACKAGE_PIN=$pin IOSTANDARD=[get_property IOSTANDARD [get_ports clk]] period_ns=$per xdc=$xdc"; close $f
set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]; set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]; if {$setup eq {} || $hold eq {} || $setup<0 || $hold<0} {error "Timing failed (setup=$setup hold=$hold); not releasing XSA"}
file copy -force $proj/ps.runs/impl_1/sys_wrapper.bit $proj/zed.bit; write_hw_platform -fixed -include_bit -force -file $proj/zed.xsa
puts "RELEASE: WNS=$setup ns WHS=$hold ns. Bitstream and XSA exported."




