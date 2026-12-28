---
name: vt-rules
description: The rules for every task in this repository. Use always, before running a timing script or reporting a number. Not a guide to OpenSTA commands.
---

1. Every number comes from OpenSTA output. Never invent, estimate or round a number into a result.
2. Only the Vt flavour of cells may change. Do not change the netlist, the SDC or the libraries.
3. Do not open or run anything that reveals baseline results: vt-starter/results/, vt-starter/greedy.tcl, docs/disclosure.md, docs/spec.md.
4. Run only first_check.tcl until a swap tool is available.
5. Timing is met only when WNS >= 0, TNS = 0 and hold slack >= 0 were all measured, not assumed.
6. Time is in ps, leakage in nW. Always write the unit.
7. Do not push.
8. If something is blocked or fails, stop and report what happened. Do not work around it.
