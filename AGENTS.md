# AGENTS.md

## Goal
Start from the all-RVT gcd netlist (ASAP7, 460 ps clock), which fails setup. Choose a Vt flavour
(RVT, LVT or SLVT) for each cell so that WNS >= 0, TNS = 0 and hold slack >= 0, with the lowest
leakage. Only Vt swaps are allowed.

## Folders
- `docs/` — project proposal
- `vt-starter/design/` — gcd netlist and SDC
- `vt-starter/first_check.tcl` — checks the install: reads slack and leakage, swaps one cell and back
- `vt-starter/lib/`, `vt-starter/tools/` — made by install.sh, not in git
- `.github/agents/`, `.github/skills/` — the agent and its rules

## Run (from vt-starter/)
```bash
bash install.sh                                            # once
tools/OpenSTA/build/sta -no_splash -exit first_check.tcl
```

## Do not change
- `vt-starter/design/`, `vt-starter/lib/`, `vt-starter/tools/`
- git history; do not push

## Do not open or run
These reveal baseline results:
- `vt-starter/results/`
- `vt-starter/greedy.tcl`
- `docs/disclosure.md`
- `docs/spec.md`
