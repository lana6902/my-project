# Spec: Vt-swap agent

## Goal
The agent chooses a Vt flavour (RVT, LVT or SLVT) for every cell of the gcd design
(ASAP7, 460 ps clock, starting from all-RVT), so that timing is met with the lowest leakage.

## Non-goals
- Changing cell size (drive strength), placement or routing.
- Building a clock tree.
- Fixing hold violations.
- Proving that a result is optimal.

## Anti-goals
The agent must not:
- Win by changing the clock, the netlist or the libraries.
- See baseline results.
- Declare success without a measurement.

We must not:
- Report only the best experiment.

## Boundary
- The agent only chooses swaps.
- OpenSTA measures timing and leakage.
- Plain code, not the agent, counts timing runs and writes the log.
- Lana approves the setup and writes the summary.

## Constraints
- At most 30 timing runs per experiment.
- Every measurement after a change counts, including the first one and a rejected try.
- One call may swap several cells; it counts as one timing run.
- Reading a report without a change (for example get_worst_paths) is not a timing run,
  but it is written to the log and reported.
- reset() is not a timing run; the measurement after it is.
- One fixed model for all experiments (name: TBD).
- The agent is told to reduce leakage as much as it can. It is not given the baseline
  numbers or any target.
- The 5 experiments are five independent sessions with the same prompt, start state and
  model; they differ only by the model's randomness.
- An experiment that fails for a technical reason (crash, lost connection) is replaced,
  and the report says so. An experiment that fails because of the agent is not replaced.

## Success criteria
- SC1 Timing met: WNS >= 0 ps, TNS = 0 ps, hold slack >= 0 ps.
- SC2 Only Vt changes: the final netlist has the same cells and connections as the start,
  apart from the Vt suffix (_75t_R, _75t_L, _75t_SL).
- SC3 Repeatable: a swap and its undo give identical results, and the same sequence of
  swaps gives the same result.
- SC4 Budget: after 30 timing runs, the tool refuses to measure.
- SC5 Result: the result of an experiment is the measured state with the lowest leakage
  that met timing (SC1).
- SC6 Success: an experiment succeeds if its result meets timing with leakage below
  97.322 nW within 30 timing runs. The agent succeeds if at least 3 of 5 experiments
  succeed. We report all 5 results and their median. For the median, an experiment that
  never met timing ranks worse than every experiment that did.
- SC7 Stretch target: leakage at or below 90.233 nW.
- SC8 Negative control: 5 control experiments, the same as SC6 but with the slack values
  shuffled between paths in what the agent sees. OpenSTA's real measurements decide the
  result. The control passes if the median leakage of the control experiments is higher
  than that of the real experiments (median ranked as in SC6).

## Limits
- Five experiments are a small sample.
- Greedy cannot swap several cells in one timing run; the agent can. The comparison of
  timing runs is therefore not like for like.
- The 97.322 nW baseline (greedy WNS rule with recovery) used 381 timing runs, and the
  90.233 nW one (greedy tns_all rule with recovery) used 11,441. Neither was limited to 30.
- With the same budget of 30 timing runs, greedy WNS had finished one step: WNS -163.98 ps,
  TNS -5105.44 ps, leakage 24.024 nW. It had not met timing.
