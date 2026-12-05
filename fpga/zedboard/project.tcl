set board [file dirname [file normalize [info script]]]
set root [file normalize $board/../..]
if {$argc ni {1 2} || [lindex $argv 0] ni {top ooc} || ($argc == 2 && [lindex $argv 1] ne "build")} {error "Usage: -tclargs top|ooc ?build?"}
set job [lindex $argv 0]; set build [expr {$argc == 2}]
set proj $root/Vivado/$job
# 열려 있는 프로젝트나 같은 이름의 생성 디렉터리가 있으면 기존 XPR을 덮어쓰지 않는다.
if {[llength [get_projects -quiet]] || [file exists $proj]} {error "Refusing to replace an open project or existing $proj"}
set f [open $root/rtl/profile.f]; set inputs [split [read $f] \n]; close $f
set sources {}
foreach line $inputs {
    set rel [string trim $line]; if {$rel eq {} || [string index $rel 0] eq "#"} continue
    # 매니페스트 항목마다 rtl/ 아래의 .v 또는 .sv 상대 경로인지, 파일이 실제로 있는지 확인한다.
    if {![regexp {^rtl/([A-Za-z0-9_]+/)*[A-Za-z0-9_]+\.(v|sv)$} $rel] || ![file isfile $root/$rel]} {error "Invalid rtl/profile.f entry: $rel"}
    lappend sources $root/$rel
}
if {![llength $sources]} {error "Empty rtl/profile.f"}
set_param board.repoPaths [list $board/boards]
create_project $job $proj -part xc7z020clg484-1
add_files -norecurse $sources; set_property FILE_TYPE SystemVerilog [get_files $sources]
if {$job eq "ooc"} {
    # OOC 제약은 s_axi_aclk에 10 ns(100 MHz) 클록만 만든다. 보드 핀은 없으며 XDC 원본은 한 줄로 유지한다.
    add_files -fileset constrs_1 -norecurse $board/ooc_100mhz.xdc
    # PS·DMA가 없는 axi_bottleneck만 out_of_context로 합성한다. 이 타이밍은 보드 전체의 결과가 아니다.
    set_property top axi_bottleneck [get_filesets sources_1]
    set_property -dict [list {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} {-mode out_of_context}] [get_runs synth_1]
    update_compile_order -fileset sources_1
    if {$build} {
        launch_runs synth_1 -jobs 2; wait_on_run synth_1
        if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Synthesis failed"}
        # 같은 합성 결과로 기본 배선을 먼저 시도한다. 타이밍을 못 맞추면 Performance_Explore로 다시 배선한다.
        foreach run {impl_1 impl_explore} {
            if {$run eq "impl_explore"} {create_run $run -parent_run synth_1 -flow [get_property FLOW [get_runs impl_1]] -strategy Performance_Explore -constrset constrs_1}
            # OOC는 route_design에서 멈춘다. 배선 완료율과 타이밍 통과 여부는 따로 검사한다.
            launch_runs $run -to_step route_design -jobs 2; wait_on_run $run
            if {[get_property PROGRESS [get_runs $run]] ne "100%"} {error "$run route failed"}
            # 배선 후 최악의 setup 여유(WNS)와 hold 여유(WHS)가 모두 있고 둘 다 0 ns 이상이어야 다음 검사로 간다.
            set w [get_property STATS.WNS [get_runs $run]]; set h [get_property STATS.WHS [get_runs $run]]
            if {$w ne {} && $h ne {} && $w >= 0 && $h >= 0} {
                # Positive slack does not cover a BRAM pin driven by asynchronous reset.
                current_run -implementation [get_runs $run]; open_run $run
                file mkdir $proj/reports
                # 타이밍이 통과한 배선에서 BRAM 주소·제어 핀을 비동기 리셋 레지스터가 구동하는지 검사한다.
                report_drc -checks {REQP-1839 REQP-1840} -file $proj/reports/drc_bram_async.rpt
                # 보고서에 REQP-1839 또는 REQP-1840의 개별 위반 번호가 있으면 실패한다. 없으면 자원 사용량을 남기고 종료한다.
                set f [open $proj/reports/drc_bram_async.rpt]; set fail [regexp {REQP-18(39|40)#} [read $f]]; close $f
                if {$fail} {error "OOC BRAM asynchronous control DRC failed"}
                report_utilization -file $proj/reports/utilization.rpt
                break
            }
            if {$run eq "impl_explore"} {error "No OOC route met timing (WNS=$w, WHS=$h)"}
        }
    }
} else {
    # 팀 기준: top=axi_bottleneck을 칩 전체 모드로 합성하고 Utilization을 비교한다. PS·DMA·fabric 래퍼는 넣지 않는다.
    # master.xdc는 존재하는 클록 포트(s_axi_aclk)에 Y9, LVCMOS33, 10 ns를 건다.
    add_files -fileset constrs_1 -norecurse $board/master.xdc
    set_property top axi_bottleneck [get_filesets sources_1]
    update_compile_order -fileset sources_1
    if {$build} {
        launch_runs synth_1 -jobs 4; wait_on_run synth_1
        if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Synthesis failed"}
        # I/O가 230개라 ZedBoard의 200개 IOB를 넘는다. 단독 top은 배치할 수 없으므로 합성까지만 수행한다.
        open_run synth_1; file mkdir $proj/reports
        report_utilization -file $proj/reports/utilization_synth.rpt
        report_utilization -hierarchical -file $proj/reports/utilization_synth_hier.rpt
        report_timing_summary -file $proj/reports/timing_synth.rpt
    }
}
puts "READY: $proj/$job.xpr"
close_project


