set root [file dirname [file dirname [file normalize [info script]]]]
set work [file join $root work_sim]
file mkdir $work
cd $work
set src [concat [glob [file join $root rtl *.v]] [glob [file join $root reference *.v]]]
foreach top {tb_jk tb_all tb_counter_v3 tb_quantizer_v3 tb_gap_v4 tb_stream_v5} {
    puts "=== $top ==="
    puts [exec xvlog {*}$src -sv [file join $root tb avgpool_v3c_check.v] [file join $root tb ${top}.sv]]
    puts [exec xelab $top -debug typical -s ${top}_snapshot]
    set result [exec xsim ${top}_snapshot -runall]
    puts $result
    if {![regexp {PASS} $result] || [regexp -nocase {fatal:|error:|FAIL} $result]} {error "Test failed: $top"}
}
puts "ALL CORE TESTS PASSED"
