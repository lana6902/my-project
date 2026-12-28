# Glossary

If an _Avoid_ word is listed under two terms, ask which one is meant.

**WNS**
Worst negative slack: the setup slack of the worst path, in ps. Negative means setup fails. Positive means time to spare.
_Avoid_: worst slack

**TNS**
Total negative slack: the sum of negative setup slack over all failing endpoints, in ps. 0 when setup is met.
_Avoid_: total slack

**hold slack**
The worst hold slack over all paths, in ps. Must be >= 0.
_Avoid_: hold WNS, worst slack

**leakage**
Total leakage power of the design, from report_power, in nW.
_Avoid_: power

**Vt flavour**
The threshold-voltage version of a cell: RVT, LVT or SLVT (suffix _75t_R, _75t_L, _75t_SL).
_Avoid_: cell size, drive strength

**timing run**
One timing update after a change, reading WNS, TNS, hold slack and leakage. A rejected try still counts. Undoing a swap is not counted.
_Avoid_: iteration, step

**baseline**
A result without a language model that the agent is compared with: all-RVT, all-LVT, all-SLVT, or a greedy rule.

**recovery**
A pass after timing is met that moves upgraded cells one Vt flavour back, keeping a move only if timing is still met.
_Avoid_: optimization, downsizing
