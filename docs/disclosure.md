# AI-usage disclosure

This file is the running record of how you used AI tools in this project: what you
delegated to them, and where your own judgement stepped in. Add **one line at the end
of every exercise session**, commit it, and keep the file to the end of the course.

Each line says three things:

1. the week;
2. what you used an AI tool for (which tool and model, and what it did);
3. how you checked the result, and what you kept, changed or rejected.

If you used no AI tool in a session, say so in the line.

The format, with an example (copy the shape, not the words):

```text
- WNN · <tool and model> · Used for: <what it did> · Checked by: <how you checked it; what you changed or rejected>
- W02 · none · Used for: nothing; I made the changes myself · Checked by: reading the files on GitHub after the merge
```

## My log

- W08 · Claude · Used for: two greedy baselines (WNS and TNS rules) with leakage recovery· Checked by: Claude ran each greedy rule twice with identical results, and separately written code gave the same leakage for both rules. That second check also showed that the TNS rule tried too few cells, so I am adding a third version that tries all cells. I opened the results file myself and checked that timing is met (WNS above 0, TNS = 0) and leakage is 101.887 nW. 