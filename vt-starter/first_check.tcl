# First check: can we read slack and leakage, and swap one cell and back?
suppress_msg 1212
foreach f {SIMPLE AO OA INVBUF SEQ} { foreach v {RVT LVT SLVT} { read_liberty lib/${f}_${v}_TT.lib } }
read_verilog design/gcd_rvt.v
link_design gcd
source design/gcd.sdc

proc leakage_nw {} {
  with_output_to_variable s { report_power -digits 6 }
  regexp {Total\s+[\d.e+-]+\s+[\d.e+-]+\s+([\d.e+-]+)} $s -> leak
  return [expr {$leak * 1e9}]
}
proc summary {tag} {
  puts [format "%-22s setup WNS %8.2f ps | TNS %9.2f | hold %6.2f | leakage %9.3f nW" $tag \
    [worst_slack -max] [total_negative_slack -max] [worst_slack -min] [leakage_nw]]
}
# flavour is R (RVT), L (LVT) or SL (SLVT)
proc swap_vt {cell flavour} {
  regsub {_75t_(R|L|SL)$} [get_property $cell ref_name] "_75t_$flavour" new
  replace_cell $cell [lindex [get_lib_cells */$new] 0]
}
proc swap_all {flavour} { foreach c [get_cells *] { swap_vt $c $flavour } }

summary "all RVT"
swap_all L;  summary "all LVT"
swap_all SL; summary "all SLVT"
swap_all R;  summary "back to all RVT"

set one [get_cells _360_]
set t [clock microseconds]
swap_vt $one L
worst_slack -max
set us [expr {[clock microseconds] - $t}]
summary "only _360_ to LVT"
puts "one swap + timing update: $us microseconds"
swap_vt $one R
summary "swapped back"
