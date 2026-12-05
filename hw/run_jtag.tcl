# XSCT: program the ZedBoard over JTAG, run inference.elf, read the result block from DDR.
#   xsct hw/run_jtag.tcl hw/build/boot-<id>
# Board: JTAG boot mode (MIO[5:3]=000), power on, PROG micro-USB connected. UART (115200 8N1) is optional.
# Timing is measured by the Cortex-A9 global timer inside the firmware, not by this PC.
# 검증한 부팅 패키지의 bit, XSA에서 꺼낸 PS 초기화 스크립트와 앱을 함께 쓴다.
if {$argc != 1} {puts stderr "usage: xsct hw/run_jtag.tcl hw/build/boot-<id>"; exit 2}
set p [file dirname [file normalize [info script]]]
set build [file normalize [lindex $argv 0]]
set bit $build/zed.bit
set init $build/ps7_init.tcl
set elf $build/inference.elf
foreach f [list $bit $init $elf $build/fsbl-build.log $build/BOOT.BIN] {if {![file isfile $f]} {puts stderr "MISSING package file: $f"; exit 2}}
connect
after 2000
# Zynq JTAG 타깃을 찾지 못하면 파일 오류와 구분되는 코드 3으로 끝낸다.
if {[catch {targets -set -filter {name =~ "xc7z*"}} e]} {
    puts "NO_BOARD: no Zynq JTAG target. Check power, JTAG boot mode jumpers and the PROG USB cable."
    exit 3
}
# 시스템 리셋을 시도한 뒤 타깃이 다시 나타날 시간을 둔다. catch는 리셋 명령 실패를 즉시 중단 사유로 삼지 않는다.
catch {rst -system}
after 3000
targets -set -filter {name =~ "xc7z*"}
# PL에는 비트스트림을 쓰고, 다음부터는 ARM 0번 코어를 골라 PS 초기화와 ELF 다운로드를 수행한다.
fpga -file $bit
targets -set -filter {name =~ "*Cortex-A9*#0"}
catch {stop}
# XSA에서 나온 초기화 절차로 PS와 DDR을 설정한 다음에야 앱을 DDR에 내려받아 실행한다.
source $init
ps7_init
ps7_post_config
dow $elf
con
# Memory can only be read while the core is stopped: wait, stop, look, resume if still running.
set w {}
# PC는 최대 12회, 매회 3초 기다린 뒤 코어를 멈춰 상태를 본다. 이 대기 간격은 펌웨어의 추론 시간이 아니다.
for {set i 0} {$i < 12} {incr i} {
    after 3000
    catch {stop}
    # DDR 0x01000000부터 report 구조체의 32비트 워드 42개를 한 번에 읽는다.
    set w [mrd -value 0x01000000 42]
    # 첫 워드가 0(초기화 전후)이나 RUN이면 관찰을 계속한다. 다른 값은 성공 또는 오류이므로 코어를 멈춘 채 빠져나온다.
    if {[lindex $w 0] != 0x0052554e && [lindex $w 0] != 0} break
    catch {con}
}
# JTAG의 부호 없는 32비트 표기를 음수 로짓으로 되돌린다. 최상위 비트가 1이면 2³²를 뺀다.
proc s32 {v} {expr {$v > 0x7fffffff ? $v - 0x100000000 : $v}}
set state [lindex $w 0]
# PASS와 RUN은 고정 표식이다. 그 외에는 상태값과 모델·명령 행·전송 단계를 표시한다.
set verdict [expr {$state == 0x50415353 ? "PASS" : ($state == 0x0052554e ? "STILL_RUNNING" : [format "FAIL state=0x%08x model=%d row=%d phase=%d" $state [lindex $w 1] [lindex $w 2] [lindex $w 3]])}]
set stamp [clock format [clock seconds] -format %Y%m%d_%H%M%S]
file mkdir $p/build/results
set out [open $p/build/results/board_run_$stamp.txt w]
# 같은 판정과 측정값을 콘솔과 시간표시가 붙은 보드 결과 파일 양쪽에 쓴다.
foreach ch [list stdout $out] {
    puts $ch "board run $stamp : $verdict (timer_Hz=[lindex $w 9])"
    # 이전 디버거 ABI를 유지한다. ResNet-20 지표는 26번 워드부터 시작한다.
    set base 26
    set n 10
    # ARM에서 따로 저장한 상위 워드를 32비트 올려 하위 워드와 합치면 실제 타이머 틱 수다.
    set ticks [expr {[lindex $w $base] + ([lindex $w [expr {$base+1}]] << 32)}]
    set raw {}
    # 각 모델의 지표 여섯 워드 뒤에서 클래스 수만큼만 읽는다. 예약된 나머지 칸은 출력하지 않는다.
    for {set k 0} {$k < $n} {incr k} {lappend raw [s32 [lindex $w [expr {$base+6+$k}]]]}
    # FPS는 저장 단위가 1/1000이라 1000으로 나눈다. 로짓은 실수 환산 전의 Q5.10 정수 그대로 기록한다.
    puts $ch [format "resnet20 ticks=%s us=%d fps=%.3f top=%d exact_errors=%d logits_raw_Q5.10= %s" $ticks [lindex $w [expr {$base+2}]] [expr {[lindex $w [expr {$base+3}]]/1000.0}] [lindex $w [expr {$base+4}]] [lindex $w [expr {$base+5}]] $raw]
    puts $ch "bit=$bit elf=$elf"
}
close $out
puts "saved $p/build/results/board_run_$stamp.txt"
# 보고서 상태가 정확히 PASS일 때만 성공한다. 여전히 실행 중이거나 오류이면 종료 코드는 1이다.
exit [expr {$state == 0x50415353 ? 0 : 1}]

