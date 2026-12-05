set_property board_part digilentinc.com:zed:part0:1.1 [current_project]
set xdc $board/master.xdc
add_files -norecurse $board/fabric.v
# master.xdc는 보드 최상위 clk에 Y9 핀, LVCMOS33, 10 ns를 적용한다. 원본 바이트를 보존하므로 여기서 설명한다.
add_files -fileset constrs_1 -norecurse $xdc
update_compile_order -fileset sources_1
create_bd_design sys
proc ip {name type} {create_bd_cell -type ip -vlnv [lindex [lsort -dictionary [get_ipdefs xilinx.com:ip:$type:*]] end] $name}
proc ax {lhs rhs} {connect_bd_intf_net [get_bd_intf_pins $lhs] [get_bd_intf_pins $rhs]}
proc net {from args} {foreach to $args {connect_bd_net [get_bd_pins $from] [get_bd_pins $to]}}
ip ps processing_system7
set_property CONFIG.preset ZedBoard [get_bd_cells ps]
# GP0는 PS가 시작하는 제어용 마스터, HP0는 DMA가 DDR에 접근하는 PS 슬레이브다. FCLK0 출력과 PL 인터럽트는 끈다.
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 1 CONFIG.PCW_USE_S_AXI_HP0 1 CONFIG.PCW_EN_CLK0_PORT 0 CONFIG.PCW_USE_FABRIC_INTERRUPT 0] [get_bd_cells ps]
# PL clock = board oscillator (master.xdc), not PS FCLK. The PS AXI ports run on the same clk.
# PL의 기준 클록은 PS가 내보내는 FCLK0이 아니라 Y9 외부 발진기의 100 MHz 입력이다.
create_bd_port -dir I -type clk -freq_hz 100000000 clk
proc clknet {args} {foreach to $args {connect_bd_net [get_bd_ports clk] [get_bd_pins $to]}}
# DDR와 FIXED_IO는 PL 주변장치가 아니라 PS7의 보드 외부 인터페이스로 내보낸다.
foreach intf {DDR FIXED_IO} {make_bd_intf_pins_external [get_bd_intf_pins ps/$intf]; set_property name $intf [get_bd_intf_ports ${intf}_0]}
ip rst proc_sys_reset
# 외부 clk를 GP0·HP0의 AXI 클록과 리셋 동기화 기준에 함께 연결한다.
clknet rst/slowest_sync_clk ps/M_AXI_GP0_ACLK ps/S_AXI_HP0_ACLK
# FCLK_RESET0_N은 클록이 아니라 PS의 active-low 리셋이다. rst가 외부 clk에 맞춰 주변장치 리셋을 해제한다.
net ps/FCLK_RESET0_N rst/ext_reset_in
ip dma axi_dma
# 단순 DMA 모드(SG 없음), 길이 필드 26비트다. DDR 쪽은 양방향 64비트, 스트림은 16비트이며 비정렬 주소 재정렬(DRE)은 쓰지 않는다.
set_property -dict [list CONFIG.c_include_sg 0 CONFIG.c_sg_length_width 26 CONFIG.c_include_mm2s_dre 0 CONFIG.c_include_s2mm_dre 0 CONFIG.c_m_axi_mm2s_data_width 64 CONFIG.c_m_axi_s2mm_data_width 64 CONFIG.c_m_axis_mm2s_tdata_width 16 CONFIG.c_s_axis_s2mm_tdata_width 16] [get_bd_cells dma]
create_bd_cell -type module -reference fabric accel
ip gp smartconnect; ip hp smartconnect
set_property -dict [list CONFIG.NUM_SI 1 CONFIG.NUM_MI 2] [get_bd_cells gp]; set_property -dict [list CONFIG.NUM_SI 2 CONFIG.NUM_MI 1] [get_bd_cells hp]
# GP0 제어 경로: CPU의 접근을 gp가 M00의 DMA 제어 레지스터와 M01의 가속기 CMD·ROUTE로 나눈다.
ax ps/M_AXI_GP0 gp/S00_AXI; ax gp/M00_AXI dma/S_AXI_LITE; ax gp/M01_AXI accel/S_AXI
# HP0 메모리 경로: MM2S는 DDR을 읽고 S2MM은 DDR에 쓴다. 두 DMA 마스터가 hp의 단일 PS 포트를 공유한다.
ax dma/M_AXI_MM2S hp/S00_AXI; ax dma/M_AXI_S2MM hp/S01_AXI; ax hp/M00_AXI ps/S_AXI_HP0
# MM2S 입력은 fabric의 ROUTE로 feature·kernel·bias 중 하나에 전달된다. 반대편 S2MM은 가속기의 16비트 로짓을 받는다.
ax dma/M_AXIS_MM2S accel/S_AXIS; ax accel/M_AXIS dma/S_AXIS_S2MM
# DMA 제어·메모리 채널, 가속기와 두 SmartConnect 모두 앞의 GP0·HP0와 같은 보드 clk로 구동한다.
clknet dma/s_axi_lite_aclk dma/m_axi_mm2s_aclk dma/m_axi_s2mm_aclk accel/aclk gp/aclk hp/aclk
# rst의 active-low 출력을 DMA·가속기·두 SmartConnect에 공통 배선한다.
net rst/peripheral_aresetn dma/axi_resetn accel/aresetn gp/aresetn hp/aresetn
# PS 주소 공간에서 DMA 제어는 0x40400000부터 64 KiB, 가속기는 0x60000000부터 8 KiB다(CMD +0x0000, ROUTE +0x1000).
assign_bd_address -offset 0x40400000 -range 64K -target_address_space [get_bd_addr_spaces ps/Data] [get_bd_addr_segs dma/S_AXI_LITE/Reg]
assign_bd_address -offset 0x60000000 -range 8K -target_address_space [get_bd_addr_spaces ps/Data] [get_bd_addr_segs -of_objects [get_bd_intf_pins accel/S_AXI]]
# MM2S와 S2MM 각각에 HP0의 DDR 하위 512 MiB(0x00000000~0x1FFFFFFF)를 매핑한다.
foreach sp {Data_MM2S Data_S2MM} {assign_bd_address -offset 0 -range 512M -target_address_space [get_bd_addr_spaces dma/$sp] [get_bd_addr_segs ps/S_AXI_HP0/HP0_DDR_LOWOCM]}
# 블록 설계의 인터페이스·주소 연결이 유효한지 확인한 뒤 저장한다. 실제 보드 전송을 시험하지는 않는다.
validate_bd_design; save_bd_design
file mkdir $proj/reports
# PS7·DMA·리셋의 적용 CONFIG 값과 각 주소 공간의 OFFSET·RANGE를 기록해 실제 설정을 대조할 수 있게 한다.
foreach {c name} {ps ps7 dma dma rst reset} {set f [open $proj/reports/$name.txt w]; foreach key [lsort [list_property [get_bd_cells $c]]] {if {[string match CONFIG.* $key]} {puts $f "$key=[get_property $key [get_bd_cells $c]]"}}; close $f}
set f [open $proj/reports/address_map.txt w]; foreach as [get_bd_addr_spaces] {foreach seg [get_bd_addr_segs -of_objects $as] {puts $f "$as $seg [get_property OFFSET $seg] [get_property RANGE $seg]"}}; close $f
# 보드 프리셋 검사는 DDR 부품명·UART1의 MIO 48~49·DDR 끝 주소를 기대값과 비교한다.
foreach {key expect} {PCW_UIPARAM_DDR_PARTNO {MT41J128M16 HA-15E} PCW_UART1_UART1_IO {MIO 48 .. 49} PCW_DDR_RAM_HIGHADDR 0x1FFFFFFF} {set actual [get_property CONFIG.$key [get_bd_cells ps]]; if {![string equal -nocase $actual $expect]} {error "ZedBoard preset failed: $key=$actual expected $expect"}}
# BD 출력을 생성하고 PS·DMA·가속기를 포함한 sys_wrapper를 통합 합성의 최상위로 삼는다.
set bd [get_files sys.bd]; set_property synth_checkpoint_mode None $bd; generate_target all $bd; add_files -norecurse [make_wrapper -files $bd -top]; set_property top sys_wrapper [get_filesets sources_1]; update_compile_order -fileset sources_1
# 통합 설계는 배선 후 물리 최적화를 포함하는 전략을 쓴다. build가 없으면 프로젝트 구성까지만 수행한다.
set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
if {!$build} {return}
launch_runs synth_1 -jobs 2; wait_on_run synth_1; if {[get_property PROGRESS [get_runs synth_1]] ne {100%}} {error "Synthesis failed"}
# 합성 뒤 배치·배선과 비트스트림 생성이 완료되어야 구현 결과를 열어 아래 보고서와 배포 조건을 검사한다.
launch_runs impl_1 -to_step write_bitstream -jobs 2; wait_on_run impl_1; if {[get_property PROGRESS [get_runs impl_1]] ne {100%}} {error "Implementation failed"}; open_run impl_1
# 통합 배선의 setup·hold와 미제약 경로, 자원 사용량, 추정 전력, 배선 상태, 전체 DRC·타이밍 제약 진단을 기록한다. 전력은 실측값이 아니다.
report_timing_summary -delay_type min_max -report_unconstrained -file $proj/reports/timing.rpt; report_utilization -file $proj/reports/utilization.rpt; report_power -file $proj/reports/power.rpt; report_route_status -file $proj/reports/route.rpt; report_drc -file $proj/reports/drc.rpt; check_timing -verbose -file $proj/reports/check_timing.rpt
# No register with an asynchronous reset may drive a BRAM address/control pin (REQP-1839/1840).
# 전체 DRC 보고와 별도로 BRAM 주소·제어 핀의 비동기 리셋 관련 위반(REQP-1839/1840)이 하나라도 있으면 배포를 중단한다.
report_drc -checks {REQP-1839 REQP-1840} -file $proj/reports/drc_bram_async.rpt; set f [open $proj/reports/drc_bram_async.rpt]; set nb [regexp -all {REQP-18(39|40)#} [read $f]]; close $f; if {$nb} {error "BRAM async-control DRC still present: $nb"}
# 구현 결과에 clk가 있고 clk 포트가 Y9·10 ns인지 확인한다. IOSTANDARD는 보고서에 기록하지만 이 조건에서 비교하지 않는다.
set ck [get_clocks]; set pin [get_property PACKAGE_PIN [get_ports clk]]; set per [get_property PERIOD [get_clocks clk]]; if {[lsearch -exact $ck clk] < 0 || $pin ne {Y9} || $per != 10.0} {error "Clock is not the board XDC clock: clocks=$ck pin=$pin period=$per"}; set f [open $proj/reports/clock.txt w]; puts $f "clocks=$ck port=clk PACKAGE_PIN=$pin IOSTANDARD=[get_property IOSTANDARD [get_ports clk]] period_ns=$per xdc=$xdc"; close $f
# 가장 빠듯한 setup(max)과 hold(min)의 여유가 모두 0 ns 이상이어야 한다. 값이 없거나 음수면 XSA를 내보내지 않는다.
set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]; set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]; if {$setup eq {} || $hold eq {} || $setup<0 || $hold<0} {error "Timing failed (setup=$setup hold=$hold); not releasing XSA"}
# 검사를 통과한 sys_wrapper.bit을 zed.bit으로 복사하고 같은 비트스트림을 포함한 고정 하드웨어 플랫폼 zed.xsa를 쓴다.
file copy -force $proj/ps.runs/impl_1/sys_wrapper.bit $proj/zed.bit; write_hw_platform -fixed -include_bit -force -file $proj/zed.xsa
puts "RELEASE: WNS=$setup ns WHS=$hold ns. Bitstream and XSA exported."




