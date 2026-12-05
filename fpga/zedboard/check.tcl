# Verify the saved projects, not the in-memory design that created them.
set board [file dirname [file normalize [info script]]]
set root [file normalize $board/../..]
set f [open $root/rtl/profile.f]; set lines [split [read $f] \n]; close $f
set_param board.repoPaths [list $board/boards]
foreach job {top ooc} {
    set proj $root/Vivado/$job
    # 생성 중인 설계 대신 디스크에 저장된 top·OOC XPR을 각각 읽기 전용으로 다시 연다.
    open_project -read_only $proj/$job.xpr
    set rtl {}; foreach line $lines {
        set rel [string trim $line]; if {$rel eq {} || [string index $rel 0] eq "#"} continue
        set src [file normalize $root/$rel]
        # profile.f의 각 RTL이 해당 경로에 실제로 있고 프로젝트에도 정확히 한 번 조회되는지 확인한다.
        if {[llength [get_files -quiet $src]] != 1 || ![file isfile $src]} {error "Missing manifest source $src"}
        lappend rtl $src
    }
    # constrs_1에는 해당 프로젝트의 XDC 하나만 허용한다. top은 master.xdc, OOC는 ooc_100mhz.xdc다.
    set expected [expr {$job eq "top" ? "master.xdc" : "ooc_100mhz.xdc"}]
    set xdc [get_files -of_objects [get_filesets constrs_1]]
    if {[llength $xdc] != 1 || [file normalize $xdc] ne [file normalize $board/$expected]} {error "Unexpected constraint set: $xdc"}
    set top [get_property TOP [get_filesets sources_1]]
    # 두 프로젝트 모두 최상위는 axi_bottleneck이다. top은 칩 전체 합성, OOC는 out_of_context 합성이다.
    set mode [get_property {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} [get_runs synth_1]]
    if {$top ne "axi_bottleneck" || ($job eq "ooc") != ($mode eq "-mode out_of_context")} {error "Wrong $job project: top=$top mode=$mode"}
    foreach src [get_files -of_objects [get_filesets sources_1]] {
        # sources_1의 파일은 모두 저장소 안에 실재해야 하고, 보드 디렉터리 밖의 소스는 profile.f에도 있어야 한다.
        if {![file isfile $src] || ![string match -nocase "$root/*" [file normalize $src]]} {error "Missing/external project source: $src"}
        if {![string match -nocase "$board/*" [file normalize $src]] && [lsearch -exact $rtl [file normalize $src]] < 0} {error "Source outside the manifest: $src"}
    }
    puts "PASS_XPR job=$job top=$top manifest=[llength $rtl] xdc=$xdc root=$root"
    close_project
}
