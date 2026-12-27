# The value-flow review — why no significant perf movement lately
# (round 222 cont., 2026-12-27; the user's question: "we have not seen
# significant performance improvements in tests for a long time")

## The facts from the record

**The last four value-bearing adoptions, chronologically:**

| When | What | The value |
|---|---|---|
| 2026-11-08 (r139 c9) | PROMPT_STEPS=0 | d8192 c2 **2.8×** (17.3 → 48.2 t/s) |
| 2026-11-12 (r141 c16) | shared-budgets | c4 aggregate **+6.1%** |
| 2026-12-15 (r207) | pcs6val (kept-states 6 GiB) | resume value: turn-2 **2 s** vs 160 s |
| 2026-12-25 (r216) | GRAPHS | aggregate decode **+5.7%**, c2/c4 cells +27/+20/+30% |

**Since 2026-12-25 (rounds 217–222): zero adopted perf.** The arc:
the v1.5.0 fold (hygiene), the prefillprof instrument, then three
levers measured NO in a row (chunk4096 −6% regression, opval flat,
qkvval compute-floor), plus ~9 campaign windows on 2026-12-27 alone
with 6+ voids among them.

**The anchor rows tell the same story**: decode solo 74.5 t/s last
moved 2026-12-02; prefill 1,524 tok/s last moved 2026-11-19; ITL
14.5 ms, the TTFT cells — all November/early-December receipts. The
GRAPHS win (Dec 25) never re-dated a row — it moved the AGGREGATE
cells, not the anchors' solo forms.

## Why — three structural reasons, none a mystery

**1. The cheap levers are genuinely gone.** The round-218-cont clean
anatomy re-ground the instrument and exposed that the OLD section
numbers were mixed buckets (the "router 693 ms" was attention + glue
+ select mixed). The levers the old anatomy pointed at were partly
misreads: the select is ~13 ms/pass, the expert path already runs
the grouped one-call form (002-exl3prompt, adopted November), and
the remaining blocks (experts 444 ms, attention ~360 ms, fills
185 ms per pass) measured at their COMPUTE FLOORS. Three levers in
a row now confirmed it: re-chunking regressed, the piece count's
default is optimal, re-batching a compute-floor stage is worthless.

**2. The work mix since round 210 was dominated by
value-KEEPING, not value-MAKING — by design.** Eight release folds
in fourteen days (v1.4.4 → v1.5.0), each a rebase + revalidate of
the whole store; the quality battery; the round-213 card battery
(closed front (a)). This work produces no new perf — it PROTECTS
the 94-hardmode/74.5 tok/s/1,524 tok/s state across upstream
drift. It is the standing discipline's cost, and it has kept
quality intact through 32 bumps.

**3. The process is eating its own window budget.** 81 void
mentions in the log; the recent arcs burned 3 voids on chunk4096
staging, 3 on qkvval staging (one witness false-negative class
repeated), plus the knob/valvoid history. Roughly half of the
recent GPU window spend went to staging defects and instrument
repairs, not measurements.

## Where the remaining value actually is

- **Upstream folds** — the ONLY source of recent adopted perf
  (GRAPHS was upstream's feature). The fold cadence is working;
  keep it. Each fold also carries upstream's own perf work free.
- **The Mia v2-4bpw mul1 pack** — the LAST large claimed number on
  the board (~2× prefill, the fork's receipt). BLOCKED: the engine
  admission refuses mul1 codebooks on the native path; the port is
  the fork's dual-path mul1 dispatch — heavy engine work, desk-
  blocked at the B1 brief (docs/STAGE_BRIEF_v2qual.md).
- **A genuinely new kernel design** — the expert path's per-row
  select/combine floors would need a different kernel
  architecture, not a patch. Unfunded until the user directs it.
- **Quality/capacity/resume value** — the recent WINS landed here
  (pcs6val's 2 s resume, giant4val's four-giant-window shape).
  User-visible, real, and cheaper than perf hunts.

## The recommendation

1. **Stop perf hunting on this engine generation.** The floors are
   measured; three NOs in a row is the record saying so. Retire the
   standing "next lever" expectation until the next release fold
   lands something measurable.
2. **Keep the fold cadence** — it is where value actually flows
   (GRAPHS, the 012/013 members, the upstream fixes).
3. **Decide the mul1 question deliberately**: fund the dual-path
   port (the ~2× prefill claim is the board's last big number), or
   close the B1 brief permanently. Parking it undecided keeps a
   false "next big thing" alive.
4. **Fix the void tax**: the witness-reading rule (read the layer
   the variable actually lives in; verify with a desk grep before
   the window) is now written into the qkvval receipts — apply it
   as a stage-gate habit so staging defects stop consuming windows.
