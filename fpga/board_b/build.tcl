# build.tcl — Vivado batch build for Board B (GATE, device machine only).
# Usage:  vivado -mode batch -source fpga/board_b/build.tcl
#
# Runs create_project -> synth -> impl -> bitstream and prints a compact timing
# summary. Gate on WNS >= 0. launch_runs uses -jobs 1 to serialise per-IP synth
# (avoids a parallel-spawn segfault on report_utilization, per the framework).

source [file join [file dirname [info script]] "create_project.tcl"]

set rundir [file join [get_property directory [current_project]] \
                      "[current_project].runs/impl_1"]
set bitstream_file [file join $rundir "system_wrapper.bit"]

proc run_until {expected_file run_name args} {
    set max_retries 5
    for {set attempt 1} {$attempt <= $max_retries} {incr attempt} {
        if {[catch {launch_runs $run_name -jobs 1 {*}$args} err]} {
            puts "INFO: launch_runs raised: $err"
        }
        catch {wait_on_run $run_name}
        if {[file exists $expected_file]} {
            puts "    attempt $attempt: $expected_file produced"
            return
        }
        puts "    attempt $attempt: $expected_file NOT produced; resetting failed runs"
        foreach r [get_runs -filter "STATUS =~ *ERROR*" -quiet] {
            puts "      resetting failed sub-run: $r"
            catch {reset_run $r}
        }
        set status [get_property STATUS [get_runs $run_name]]
        if {![regexp -nocase "complete" $status]} {
            puts "      $run_name not Complete (status: $status); reset"
            catch {reset_run $run_name}
        }
    }
    puts "ERROR: $expected_file never produced after $max_retries attempts"
    exit 1
}

puts "\n=== Synthesis + Implementation + Bitstream ==="
run_until $bitstream_file impl_1 -to_step write_bitstream

# Timing summary (gate: WNS >= 0)
set tsr [file join $rundir "system_wrapper_timing_summary_routed.rpt"]
if {[file exists $tsr]} {
    puts "\n=== Timing summary ==="
    set fp [open $tsr r]
    set printed 0
    while {[gets $fp line] >= 0 && $printed < 8} {
        if {[regexp {WNS|Worst|Timing constraints|design failed|design met} $line]} {
            puts "    $line"
            incr printed
        }
    }
    close $fp
}

puts "\n=== Build complete ==="
puts "    Bitstream: $bitstream_file"
puts "    GATE: confirm WNS >= 0 in the timing summary above before sign-off."
exit 0
