# Greedy Vt-swap baseline (no language model), with an optional leakage-recovery pass.
# Greedy: each step collects candidate cells (rule wns: the worst setup path; rule tns:
# the worst path of every failing endpoint; rule tns_all: every cell that can still be
# upgraded), tries upgrading each by one Vt level
# (R -> L -> SL), undoes each try, and keeps the single swap chosen by the rule. Stops when setup and hold are met, when no swap improves, or when hold
# breaks.
# Recovery (only after greedy met timing): tries to move upgraded cells one level back,
# largest leakage saving first, keeping a move only if setup and hold still hold.
#
# Run from vt-starter/:  tools/OpenSTA/build/sta -no_splash -exit greedy.tcl
# Choose the rule with an environment variable (default wns):
#   RULE=tns tools/OpenSTA/build/sta -no_splash -exit greedy.tcl

# ---------- settings ----------
# A rule is a pair of procs: cands_$RULE (which cells to try) and pick_$RULE (which to keep).
set RULE          [expr {[info exists ::env(RULE)] ? $::env(RULE) : "wns"}]
if {$RULE ni {wns tns tns_all}} { error "unknown RULE '$RULE' (use wns, tns or tns_all)" }
set CSV_PATH      results/greedy_${RULE}.csv
set RECOVERY      1                    ;# 1 = run leakage recovery after a successful greedy
set REC_CSV_PATH  results/greedy_${RULE}_recovery.csv
set MAX_STEPS     1000                 ;# safety net against an endless loop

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
# One level down; empty when the cell is already RVT (or has no Vt suffix).
proc prev_flavour {v} {
  switch -- $v { SL { return L } L { return R } default { return "" } }
}
proc leakage_nw {} {
  with_output_to_variable s { report_power -digits 6 }
  regexp {Total\s+[\d.e+-]+\s+[\d.e+-]+\s+([\d.e+-]+)} $s -> leak
  return [expr {$leak * 1e9}]
}
proc timing_met {m} {
  expr {[dict get $m wns] >= 0 && [dict get $m tns] == 0 && [dict get $m hold] >= 0}
}
proc count_flavours {} {
  set n [dict create L 0 SL 0]
  foreach c [get_cells *] {
    set v [flavour_of $c]
    if {[dict exists $n $v]} { dict incr n $v }
  }
  return $n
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

# Cells on the given path ends, in order (endpoint first), no duplicates, no ports.
proc path_cells {path_ends} {
  set cells {}
  set seen [dict create]
  foreach pe $path_ends {
    foreach pin [[$pe path] pins] {
      if {[$pin is_top_level_port]} { continue }
      set c [$pin instance]
      set name [get_full_name $c]
      if {[dict exists $seen $name]} { continue }
      dict set seen $name 1
      lappend cells $c
    }
  }
  return $cells
}

# ---------- candidate sets ----------
# Rule wns: cells on the current worst setup path.
proc cands_wns {} {
  path_cells [lrange [find_timing_paths -path_delay max -group_path_count 1 -sort_by_slack] 0 0]
}
# Rule tns: cells on the worst path of every failing setup endpoint, worst endpoint
# first. TNS is the sum of these paths' negative slacks. A cell off these paths can
# still change TNS (rule tns_all found such cells, e.g. _309_); why is not yet known.
proc cands_tns {} {
  set failing {}
  foreach pe [find_timing_paths -path_delay max -slack_max 0 -endpoint_path_count 1 \
                -group_path_count 1000000 -sort_by_slack] {
    if {[$pe slack] < 0} { lappend failing $pe }
  }
  path_cells $failing
}
# Rule tns_all: every cell in the design that can still go up one level.
proc cands_tns_all {} {
  set cells {}
  foreach c [get_cells *] {
    if {[next_flavour [flavour_of $c]] ne ""} { lappend cells $c }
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

# Rule tns: best TNS gain per added leakage, only among swaps that improve TNS.
proc pick_tns {cands} {
  set best ""
  set best_ratio 0
  foreach c $cands {
    set dtns [dict get $c dtns]
    if {$dtns <= 0} { continue }
    set ratio [expr {$dtns / max([dict get $c dleak], 1e-12)}]
    if {$best eq "" || $ratio > $best_ratio} { set best $c; set best_ratio $ratio }
  }
  return $best
}

# Rule tns_all: same choice as tns, over a larger candidate set.
proc pick_tns_all {cands} { pick_tns $cands }

# ---------- greedy ----------
proc log_step {csv step cell from to m} {
  global TIMING_RUNS
  set line [format "%d,%s,%s,%s,%.2f,%.2f,%.2f,%.3f,%d" $step $cell $from $to \
    [dict get $m wns] [dict get $m tns] [dict get $m hold] [dict get $m leak] $TIMING_RUNS]
  puts $csv $line
  puts [format "step %4d  %-12s %-2s -> %-2s  WNS %8.2f  TNS %9.2f  hold %6.2f  leak %9.3f  runs %5d" \
    $step $cell $from $to [dict get $m wns] [dict get $m tns] [dict get $m hold] \
    [dict get $m leak] $TIMING_RUNS]
}

# Returns a dict: state (final measurement), reason, steps, met (1/0), and
# upgrade_leak: cell name -> {flavour reached -> leakage that upgrade added, nW}.
proc run_greedy {rule csv_path max_steps} {
  file mkdir [file dirname $csv_path]
  set csv [open $csv_path w]
  puts $csv "step,cell,from,to,wns_ps,tns_ps,hold_ps,leakage_nw,timing_runs"

  set cur [measure]
  log_step $csv 0 "" "" "" $cur
  set step 0
  set reason ""
  set upgrade_leak [dict create]
  while {1} {
    if {[timing_met $cur]} { set reason "timing met (setup and hold)"; break }
    if {[dict get $cur hold] < 0} { set reason "hold violated; greedy does not fix hold"; break }
    if {$step >= $max_steps} { set reason "reached MAX_STEPS ($max_steps)"; break }

    # Try every one-level upgrade on the worst path, undoing each one.
    set cands {}
    foreach cell [cands_$rule] {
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
    if {[llength $cands] == 0} { set reason "stuck: every candidate cell is already SLVT"; break }

    set best [pick_$rule $cands]
    if {$best eq ""} { set reason "stuck: no one-level swap among the candidates improves [string toupper $rule]"; break }

    # Keep the chosen swap. Swap-back restores identical results, so the measured
    # numbers of the candidate are the new state; no extra timing run is needed.
    swap_vt [dict get $best cell] [dict get $best to]
    set cur [dict get $best m]
    set name [get_full_name [dict get $best cell]]
    dict set upgrade_leak $name [dict get $best to] [dict get $best dleak]
    incr step
    log_step $csv $step $name [dict get $best from] [dict get $best to] $cur
  }
  close $csv
  return [dict create state $cur reason $reason steps $step met [timing_met $cur] \
    upgrade_leak $upgrade_leak]
}

# ---------- leakage recovery ----------
# Moves upgraded cells one level back while setup and hold stay met.
# The saving of moving a cell back from flavour v is the leakage its upgrade to v
# added during greedy (leakage is per cell, so no timing run is needed to rank).
# Every try is one timing run; a rejected try is undone without a run.
# Passes repeat over all upgraded cells until a full pass accepts nothing.
# Returns a dict: state, tries, accepted (list of {cell from to saving}), passes,
# predicted_saving.
proc recover_leakage {cur upgrade_leak csv_path} {
  file mkdir [file dirname $csv_path]
  set csv [open $csv_path w]
  puts $csv "pass,cell,from,to,saving_nw,accepted,wns_ps,tns_ps,hold_ps,leakage_nw,timing_runs"
  global TIMING_RUNS

  set tries 0
  set accepted {}
  set predicted 0.0
  set pass 0
  while {1} {
    incr pass
    # Candidates: every cell that is not RVT now, largest saving first, ties by name.
    set cands {}
    foreach c [get_cells *] {
      set from [flavour_of $c]
      set to [prev_flavour $from]
      if {$to eq ""} { continue }
      set name [get_full_name $c]
      lappend cands [list $name $from $to [dict get $upgrade_leak $name $from]]
    }
    # lsort is a stable merge sort, so equal savings keep the name order.
    set cands [lsort -index 0 $cands]
    set cands [lsort -real -decreasing -index 3 $cands]

    set n_acc 0
    foreach cand $cands {
      lassign $cand name from to saving
      set cell [get_cells $name]
      swap_vt $cell $to
      set m [measure]
      incr tries
      set ok [timing_met $m]
      if {$ok} {
        set cur $m
        incr n_acc
        lappend accepted [list $name $from $to $saving]
        set predicted [expr {$predicted + $saving}]
      } else {
        swap_vt $cell $from
      }
      puts $csv [format "%d,%s,%s,%s,%.3f,%d,%.2f,%.2f,%.2f,%.3f,%d" $pass $name $from $to \
        $saving $ok [dict get $m wns] [dict get $m tns] [dict get $m hold] [dict get $m leak] \
        $TIMING_RUNS]
      puts [format "pass %d  %-12s %-2s -> %-2s  saving %7.3f  %-8s  WNS %8.2f  leak %9.3f  runs %5d" \
        $pass $name $from $to $saving [expr {$ok ? "kept" : "undone"}] [dict get $m wns] \
        [dict get $m leak] $TIMING_RUNS]
    }
    if {$n_acc == 0} { break }
  }
  close $csv
  return [dict create state $cur tries $tries accepted $accepted passes $pass \
    predicted_saving $predicted]
}

# Re-measure the current state from scratch (not counted) and compare with the
# numbers carried forward.
proc check_state {cur label} {
  global TIMING_RUNS
  set check [measure]
  incr TIMING_RUNS -1
  foreach k {wns tns hold leak} {
    if {abs([dict get $check $k] - [dict get $cur $k]) > 1e-6} {
      puts "WARNING ($label): $k re-measured as [dict get $check $k], carried [dict get $cur $k]"
    }
  }
}

# ---------- run ----------
set t_greedy [clock milliseconds]
set g [run_greedy $RULE $CSV_PATH $MAX_STEPS]
set t_greedy_end [clock milliseconds]
set g_state [dict get $g state]
set g_runs $TIMING_RUNS
set g_counts [count_flavours]
check_state $g_state "after greedy"

set r ""
if {$RECOVERY && [dict get $g met]} {
  puts ""
  set t_rec [clock milliseconds]
  set r [recover_leakage $g_state [dict get $g upgrade_leak] $REC_CSV_PATH]
  set t_rec_end [clock milliseconds]
  check_state [dict get $r state] "after recovery"
}

# ---------- summary ----------
proc summary_row {label m counts runs ms} {
  puts [format "%-16s %8.2f %9.2f %6.2f %10.3f %5d %4d %4d %6d %7d" $label \
    [dict get $m wns] [dict get $m tns] [dict get $m hold] [dict get $m leak] \
    [expr {[dict get $counts L] + [dict get $counts SL]}] [dict get $counts L] \
    [dict get $counts SL] $runs $ms]
}
set n_cells [llength [get_cells *]]
puts ""
puts "=== summary (rule: $RULE, $n_cells cells) ==="
puts "greedy stopped because: [dict get $g reason] (steps: [dict get $g steps])"
puts [format "%-16s %8s %9s %6s %10s %5s %4s %4s %6s %7s" \
  "" "WNS ps" "TNS ps" "hold" "leak nW" "swap" "LVT" "SLVT" "runs" "ms"]
summary_row "after greedy" $g_state $g_counts $g_runs [expr {$t_greedy_end - $t_greedy}]
if {$r ne ""} {
  set r_state [dict get $r state]
  summary_row "after recovery" $r_state [count_flavours] [dict get $r tries] \
    [expr {$t_rec_end - $t_rec}]
  puts [format "%-16s %58s %6d %7d" "total" "" $TIMING_RUNS [expr {$t_rec_end - $t_greedy}]]
  puts ""
  puts "recovery: [dict get $r passes] passes, [dict get $r tries] tries,\
 [llength [dict get $r accepted]] moves kept"
  foreach a [dict get $r accepted] {
    lassign $a name from to saving
    puts [format "  %-12s %-2s -> %-2s  saving %7.3f nW" $name $from $to $saving]
  }
  set measured [expr {[dict get $g_state leak] - [dict get $r_state leak]}]
  puts [format "leakage saved: measured %.3f nW, predicted from greedy log %.3f nW" \
    $measured [dict get $r predicted_saving]]
  puts "log: $REC_CSV_PATH"
} elseif {$RECOVERY} {
  puts "recovery skipped: greedy did not meet timing"
}
puts "log: $CSV_PATH"
puts "runtime total with loading: [expr {[clock milliseconds] - $t_start}] ms"
