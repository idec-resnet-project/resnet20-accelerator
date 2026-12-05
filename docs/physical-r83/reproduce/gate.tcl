proc text {path} {set f [open $path]; set s [read $f]; close $f; return $s}
proc gate {job dir run} {
    report_timing_summary -delay_type min_max -report_unconstrained -file $dir/timing.rpt
    foreach {d n} {max setup min hold} {report_timing -delay_type $d -path_type full_clock_expanded -input_pins -max_paths 3 -file $dir/$n.rpt}
    check_timing -verbose -file $dir/check_timing.rpt
    report_utilization -file $dir/utilization.rpt
    report_route_status -file $dir/route.rpt
    report_clocks -file $dir/clocks.rpt
    report_exceptions -file $dir/exceptions.rpt
    report_drc -file $dir/drc.rpt
    report_drc -checks {REQP-1839 REQP-1840} -file $dir/drc_bram_async.rpt
    set f [open $dir/gate.txt w]; fconfigure $f -buffering line
    set target [get_property PART [current_project]]; set top [get_property TOP [get_filesets sources_1]]
    set port [expr {$job eq "ps" ? "clk" : "s_axi_aclk"}]; set ck [get_clocks -of_objects [get_ports $port]]
    if {$target ne "xc7z020clg484-1" || $top ne [expr {$job eq "ps" ? "sys_wrapper" : "axi_bottleneck"}] || [llength [get_clocks]] != 1 || $ck ne "clk" || [get_property PERIOD $ck] != 10.0} {error "Design or clock mismatch: $target $top $ck"}
    puts $f "part=$target top=$top clock=$ck port=$port period=[get_property PERIOD $ck] run=$run strategy=[get_property STRATEGY [get_runs $run]]"
    if {$job eq "ps"} {
        set pin [get_property PACKAGE_PIN [get_ports clk]]; set std [get_property IOSTANDARD [get_ports clk]]; set bp [get_property BOARD_PART [current_project]]
        puts $f "board=$bp pin=$pin iostandard=$std"; if {$pin ne "Y9" || $std ne "LVCMOS33" || $bp ne "digilentinc.com:zed:part0:1.1"} {error "Wrong board/clock pin standard"}
    }
    set r [text $dir/route.rpt]
    foreach {var phrase} {n {of routable nets} full {of fully routed nets} err {of nets with routing errors}} {
        if {![regexp [format {%s\.+\s*:\s*([0-9]+)} $phrase] $r -> $var]} {error "Missing route metric: $phrase"}
    }
    puts $f "fully_routed=$full routable=$n errors=$err"; if {$n <= 0 || $n != $full || $err != 0} {error "Incomplete route"}
    set c [text $dir/check_timing.rpt]
    foreach key {no_clock constant_clock pulse_width_clock unconstrained_internal_endpoints no_input_delay no_output_delay multiple_clock generated_clocks loops partial_input_delay partial_output_delay latch_loops} {
        if {![regexp [format {checking %s \(([0-9]+)\)} $key] $c -> count]} {error "Missing check_timing $key"}
        puts $f "$key=$count"; if {$count != 0 && !($job eq "ooc" && $key in {no_input_delay no_output_delay})} {error "check_timing: $key=$count"}
    }
    set d [text $dir/drc.rpt]; set b [text $dir/drc_bram_async.rpt]; if {![regexp {Checks found:\s*0\M} $b]} {error "BRAM async control DRC violations or absent report"}
    if {![regexp {Checks found:\s*([0-9]+)} $d -> checks]} {error "Missing DRC totals"}
    set accounted 0; set allowed [expr {$job eq "ps" ? {DPOP-2 RTSTAT-10 REQP-165 REQP-181} : {DPOP-2 ZPS7-1}}]
    foreach l [split $d \n] {
        if {[regexp {^\|\s*([A-Z][A-Z0-9]*-[0-9]+)\s*\|\s*([^|]+)\|[^|]+\|\s*([0-9]+)\s*\|} $l -> rule sev num]} {
            set sev [string trim $sev]; puts $f "DRC $rule $sev $num"
            if {$sev ni {Warning Advisory} || $rule ni $allowed} {error "Review new DRC $rule ($sev): $dir/drc.rpt"}; incr accounted $num
        }
    }
    if {$accounted != $checks} {error "DRC accounting mismatch"}
    set s [text $dir/timing.rpt]; set row {}; foreach l [split $s \n] {set tok [regexp -all -inline {\S+} $l]; if {[llength $tok] == 12 && [string is double -strict [lindex $tok 0]]} {set row $tok; break}}
    if {[llength $row] != 12} {error "Missing timing summary row"}
    foreach v $row {if {![string is double -strict $v]} {error "Non-numeric timing row: $row"}}
    lassign $row w tns sf st h ths hf ht pw tpw pf pt
    puts $f "WNS=$w TNS=$tns setup_failing=$sf setup_total=$st WHS=$h THS=$ths hold_failing=$hf hold_total=$ht WPWS=$pw TPWS=$tpw pulse_failing=$pf pulse_total=$pt"
    if {$st <= 0 || $ht <= 0 || $pt <= 0} {error "No timed endpoints"}
    set pass [expr {$w>=0 && $h>=0 && $pw>=0 && $tns==0 && $ths==0 && $tpw==0 && $sf==0 && $hf==0 && $pf==0}]
    puts $f "TIMING_PASS=$pass"; close $f; return $pass
}
