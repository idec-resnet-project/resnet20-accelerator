# XSCT: program the ZedBoard over JTAG, run inference.elf, read the result block from DDR.
#   xsct run_jtag.tcl
# Board: JTAG boot mode (MIO[5:3]=000), power on, PROG micro-USB connected. UART (115200 8N1) is optional.
# Timing is measured by the Cortex-A9 global timer inside the firmware, not by this PC.
set p [file dirname [file normalize [info script]]]
set bit $p/prebuilt/zed.bit
set init $p/prebuilt/ps7_init.tcl
set elf $p/prebuilt/inference.elf
foreach f [list $bit $init $elf] {if {![file isfile $f]} {puts "MISSING $f"; exit 2}}
connect
after 2000
if {[catch {targets -set -filter {name =~ "xc7z*"}} e]} {
    puts "NO_BOARD: no Zynq JTAG target. Check power, JTAG boot mode jumpers and the PROG USB cable."
    exit 3
}
catch {rst -system}
after 3000
targets -set -filter {name =~ "xc7z*"}
fpga -file $bit
targets -set -filter {name =~ "*Cortex-A9*#0"}
catch {stop}
source $init
ps7_init
ps7_post_config
dow $elf
con
# Memory can only be read while the core is stopped: wait, stop, look, resume if still running.
set w {}
for {set i 0} {$i < 12} {incr i} {
    after 3000
    catch {stop}
    set w [mrd -value 0x01000000 42]
    if {[lindex $w 0] != 0x0052554e && [lindex $w 0] != 0} break
    catch {con}
}
proc s32 {v} {expr {$v > 0x7fffffff ? $v - 0x100000000 : $v}}
set state [lindex $w 0]
set verdict [expr {$state == 0x50415353 ? "PASS" : ($state == 0x0052554e ? "STILL_RUNNING" : [format "FAIL state=0x%08x model=%d row=%d phase=%d" $state [lindex $w 1] [lindex $w 2] [lindex $w 3]])}]
set stamp [clock format [clock seconds] -format %Y%m%d_%H%M%S]
file mkdir $p/build/results
set out [open $p/build/results/board_run_$stamp.txt w]
foreach ch [list stdout $out] {
    puts $ch "board run $stamp : $verdict (timer_Hz=[lindex $w 9])"
    foreach {name base n} {toy 10 3 resnet20 26 10} {
        set ticks [expr {[lindex $w $base] + ([lindex $w [expr {$base+1}]] << 32)}]
        set raw {}
        for {set k 0} {$k < $n} {incr k} {lappend raw [s32 [lindex $w [expr {$base+6+$k}]]]}
        puts $ch [format "%s ticks=%s us=%d fps=%.3f top=%d exact_errors=%d logits_raw_Q5.10= %s" $name $ticks [lindex $w [expr {$base+2}]] [expr {[lindex $w [expr {$base+3}]]/1000.0}] [lindex $w [expr {$base+4}]] [lindex $w [expr {$base+5}]] $raw]
    }
    puts $ch "bit=[file tail $bit] elf=[file tail $elf]"
}
close $out
puts "saved $p/build/results/board_run_$stamp.txt"
exit [expr {$state == 0x50415353 ? 0 : 1}]

