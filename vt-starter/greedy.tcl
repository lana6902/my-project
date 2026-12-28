# Greedy Vt-swap baseline (no language model).
# Each step: take the worst setup path, try upgrading each of its cells by one Vt level
# (R -> L -> SL), undo, and keep the single swap chosen by the selection rule.
# Stops when setup and hold are met, when no swap improves, or when hold breaks.
#
# Run from vt-starter/:  tools/OpenSTA/build/sta -no_splash -exit greedy.tcl

# ---------- settings ----------
set RULE      wns                      ;# selection rule: proc pick_$RULE is called
set CSV_PATH  results/greedy_wns.csv
set MAX_STEPS 1000                     ;# safety net against an endless loop

# ---------- load the design (same as first_check.tcl) ----------
set t_start [clock milliseconds]
suppress_msg 1212
foreach f {SIMPLE AO OA INVBUF SEQ} { foreach v {RVT LVT SLVT} { read_liberty lib/${f}_${v}_TT.lib } }
read_verilog design/gcd_rvt.v
link_design gcd
source design/gcd.sdc

# ---------- helpers ----------
# flavour is R (RVT), L (LVT) or SL (SLVT)
proc flavour_of {cell} {
  if {[regexp {_75t_(R|L|SL)$} [get_property $cell ref_name] -> v]} { return $v }
  return ""
}
proc swap_vt {cell flavour} {
  regsub {_75t_(R|L|SL)$} [get_property $cell ref_name] "_75t_$flavour" new
  replace_cell $cell [lindex [get_lib_cells */$new] 0]
}
# One level up; empty when the cell is already SLVT (or has no Vt suffix).
proc next_flavour {v} {
  switch -- $v { R { return L } L { return SL } default { return "" } }
}
proc leakage_nw {} {
  with_output_to_variable s { report_power -digits 6 }
  regexp {Total\s+[\d.e+-]+\s+[\d.e+-]+\s+([\d.e+-]+)} $s -> leak
  return [expr {$leak * 1e9}]
}

# One timing run: update timing and read every number we care about.
set TIMING_RUNS 0
proc measure {} {
  global TIMING_RUNS
  incr TIMING_RUNS
  return [dict create \
    wns  [worst_slack -max] \
    tns  [total_negative_slack -max] \
    hold [worst_slack -min] \
    leak [leakage_nw]]
}

# Cells on the current worst setup path, endpoint first, no duplicates, no ports.
proc worst_path_cells {} {
  set pe [lindex [find_timing_paths -path_delay max -group_path_count 1 -sort_by_slack] 0]
  set cells {}
  set seen [dict create]
  foreach pin [[$pe path] pins] {
    if {[$pin is_top_level_port]} { continue }
    set c [$pin instance]
    set name [get_full_name $c]
    if {[dict exists $seen $name]} { continue }
    dict set seen $name 1
    lappend cells $c
  }
  return $cells
}

# ---------- selection rules ----------
# Each rule gets the list of candidates (dicts with cell, to, dwns, dtns, dleak)
# and returns the chosen candidate, or "" when none qualifies.

# Rule (a): best WNS gain per added leakage, only among swaps that improve WNS.
proc pick_wns {cands} {
  set best ""
  set best_ratio 0
  foreach c $cands {
    set dwns [dict get $c dwns]
    if {$dwns <= 0} { continue }
    set ratio [expr {$dwns / max([dict get $c dleak], 1e-12)}]
    if {$best eq "" || $ratio > $best_ratio} { set best $c; set best_ratio $ratio }
  }
  return $best
}

# ---------- CSV ----------
file mkdir [file dirname $CSV_PATH]
set csv [open $CSV_PATH w]
puts $csv "step,cell,from,to,wns_ps,tns_ps,hold_ps,leakage_nw,timing_runs"
proc log_step {step cell from to m} {
  global csv TIMING_RUNS
  set line [format "%d,%s,%s,%s,%.2f,%.2f,%.2f,%.3f,%d" $step $cell $from $to \
    [dict get $m wns] [dict get $m tns] [dict get $m hold] [dict get $m leak] $TIMING_RUNS]
  puts $csv $line
  puts [format "step %4d  %-12s %-2s -> %-2s  WNS %8.2f  TNS %9.2f  hold %6.2f  leak %9.3f  runs %5d" \
    $step $cell $from $to [dict get $m wns] [dict get $m tns] [dict get $m hold] \
    [dict get $m leak] $TIMING_RUNS]
}

# ---------- greedy loop ----------
set t_loop [clock milliseconds]
set cur [measure]
log_step 0 "" "" "" $cur
set step 0
set reason ""
while {1} {
  if {[dict get $cur wns] >= 0 && [dict get $cur tns] == 0 && [dict get $cur hold] >= 0} {
    set reason "timing met (setup and hold)"; break
  }
  if {[dict get $cur hold] < 0} { set reason "hold violated; greedy does not fix hold"; break }
  if {$step >= $MAX_STEPS} { set reason "reached MAX_STEPS ($MAX_STEPS)"; break }

  # Try every one-level upgrade on the worst path, undoing each one.
  set cands {}
  foreach cell [worst_path_cells] {
    set from [flavour_of $cell]
    set to [next_flavour $from]
    if {$to eq ""} { continue }
    swap_vt $cell $to
    set m [measure]
    swap_vt $cell $from
    lappend cands [dict create cell $cell from $from to $to m $m \
      dwns  [expr {[dict get $m wns]  - [dict get $cur wns]}] \
      dtns  [expr {[dict get $m tns]  - [dict get $cur tns]}] \
      dleak [expr {[dict get $m leak] - [dict get $cur leak]}]]
  }
  if {[llength $cands] == 0} { set reason "stuck: every cell on the worst path is already SLVT"; break }

  set best [pick_$RULE $cands]
  if {$best eq ""} { set reason "stuck: no one-level swap on the worst path improves WNS"; break }

  # Keep the chosen swap. Swap-back restores identical results, so the measured
  # numbers of the candidate are the new state; no extra timing run is needed.
  swap_vt [dict get $best cell] [dict get $best to]
  set cur [dict get $best m]
  incr step
  log_step $step [get_full_name [dict get $best cell]] [dict get $best from] [dict get $best to] $cur
}
close $csv
set t_end [clock milliseconds]

# Sanity check (not counted, not timed): re-measure the final state from scratch
# and make sure it equals the numbers we carried forward.
set check [measure]
incr TIMING_RUNS -1
foreach k {wns tns hold leak} {
  if {abs([dict get $check $k] - [dict get $cur $k]) > 1e-6} {
    puts "WARNING: final $k re-measured as [dict get $check $k], carried value [dict get $cur $k]"
  }
}

# ---------- summary ----------
set n_l 0; set n_sl 0
foreach c [get_cells *] {
  switch -- [flavour_of $c] { L { incr n_l } SL { incr n_sl } }
}
puts ""
puts "=== greedy summary (rule: $RULE) ==="
puts "stopped because: $reason"
puts [format "setup WNS   %9.2f ps" [dict get $cur wns]]
puts [format "TNS         %9.2f ps" [dict get $cur tns]]
puts [format "hold        %9.2f ps" [dict get $cur hold]]
puts [format "leakage     %9.3f nW" [dict get $cur leak]]
puts "cells swapped: [expr {$n_l + $n_sl}] of [llength [get_cells *]] (LVT $n_l, SLVT $n_sl)"
puts "steps: $step"
puts "timing runs: $TIMING_RUNS"
puts "runtime: greedy loop [expr {$t_end - $t_loop}] ms, total with loading [expr {$t_end - $t_start}] ms"
puts "log: $CSV_PATH"
