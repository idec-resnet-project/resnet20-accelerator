# Verify the saved projects, not the in-memory design that created them.
set board [file dirname [file normalize [info script]]]
set root [file normalize $board/../..]
set f [open $root/rtl/profile.f]; set lines [split [read $f] \n]; close $f
set_param board.repoPaths [list $board/boards]
foreach job {ooc ps} {
    set proj $board/_gen/$job
    # 생성 중인 설계 대신 디스크에 저장된 OOC·PS XPR을 각각 읽기 전용으로 다시 연다.
    open_project -read_only $proj/$job.xpr
    set rtl {}; foreach line $lines {
        set rel [string trim $line]; if {$rel eq {} || [string index $rel 0] eq "#"} continue
        set src [file normalize $root/$rel]
        # profile.f의 각 RTL이 해당 경로에 실제로 있고 프로젝트에도 정확히 한 번 조회되는지 확인한다.
        if {[llength [get_files -quiet $src]] != 1 || ![file isfile $src]} {error "Missing manifest source $src"}
        lappend rtl $src
    }
    # constrs_1에는 해당 프로젝트의 XDC 하나만 허용한다. PS는 master.xdc, OOC는 ooc_100mhz.xdc이며 여기서는 내용 대신 정규화한 경로를 비교한다.
    set expected [expr {$job eq "ps" ? "master.xdc" : "ooc_100mhz.xdc"}]
    set xdc [get_files -of_objects [get_filesets constrs_1]]
    if {[llength $xdc] != 1 || [file normalize $xdc] ne [file normalize $board/$expected]} {error "Unexpected constraint set: $xdc"}
    set top [get_property TOP [get_filesets sources_1]]
    # PS는 sys_wrapper·ZedBoard 보드 파트·fabric.v 등록을, OOC는 axi_bottleneck 최상위와 out_of_context 합성 옵션을 확인한다.
    if {$job eq "ps"} {
        if {$top ne "sys_wrapper" || [get_property board_part [current_project]] ne "digilentinc.com:zed:part0:1.1" || ![llength [get_files -quiet $board/fabric.v]]} {error "Wrong PS project"}
        # 저장한 sys.bd에서 PS7·DMA·가속기·GP/HP SmartConnect·리셋 셀의 존재를 검사한다. 핀별 배선이나 DMA 동작 검사는 아니다.
        open_bd_design [get_files sys.bd]; foreach cell {ps dma accel gp hp rst} {if {![llength [get_bd_cells -quiet $cell]]} {error "Missing BD cell: $cell"}}
    } elseif {$top ne "axi_bottleneck" || [get_property {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} [get_runs synth_1]] ne "-mode out_of_context"} {error "Wrong OOC project"}
    foreach src [get_files -of_objects [get_filesets sources_1]] {
        # sources_1의 파일은 모두 저장소 안에 실재해야 하고, 보드 디렉터리 밖의 소스는 profile.f에도 있어야 한다.
        if {![file isfile $src] || ![string match -nocase "$root/*" [file normalize $src]]} {error "Missing/external project source: $src"}
        if {![string match -nocase "$board/*" [file normalize $src]] && [lsearch -exact $rtl [file normalize $src]] < 0} {error "Source outside the manifest: $src"}
    }
    puts "PASS_XPR job=$job top=$top manifest=[llength $rtl] xdc=$xdc root=$root"
    close_project
}
