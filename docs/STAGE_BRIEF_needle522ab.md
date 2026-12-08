# The stage brief — needle522ab: the giant-cell crash A/B — the store
# arm vs the pristine arm (the (user) patch-redundancy question)

## The question

The needle's 522K column crashed the engine twice now — at
parallel 2 (round 197) and at parallel 1 SEQUENTIAL (round 198,
the d0%-510K cell completed, the next ~432K cell crashed mid-
prefill, `CUDA_ERROR_ILLEGAL_ADDRESS` in a real compute kernel,
grid 2048x32x1). The boundary is giant-cell → giant-cell with a
monotonically growing KV store (820 → 2,212 pages of kept states
across the run). Is OUR 17-patch store the cause? The A/B: the
same back-to-back giant cells on the promoted store arm AND the
PRISTINE v1.4.0 arm (no patches) — same window, same discipline.

## The value-if-yes

- The crash attributed: the pristine arm crashes too → the defect
  is upstream's (the ECOSYSTEM watch gains an upstream-filing-
  quality finding; nothing posted upstream per the rule — the
  finding is written as data). The store arm alone crashes → the
  store carries the defect and the bisect narrows (the giant-cell
  path touches the marriage's E4M3 pages + the kept-state path).
  Neither crashes → the earlier faults were load-shaped (the
  bench's own client behavior), and the 522K column re-enters.
- The (user) redundancy question gets its decisive instrument:
  the store's VALUE is receipted per-patch; its correctness on
  the unreceipted giant-cell path is what this window measures.

## The instruments (the constants desk-measured, before)

- The arms: the promoted store arm (the standing restart) vs the
  PRISTINE arm (PATCHES="" — config.sh's own default; the
  prepare fingerprint changes, the image rebuilds — ~7 min).
- The load: `--needle-only --needle-lengths 1 --needle-depths 5`
  — the 522K column at all five depths (~29 min/arm). CORRECTED
  from the first staging (the round-199 lesson):
  `--needle-lengths`/`--needle-depths` are STEP COUNTS, not
  values — the first staging passed `--needle-lengths 522240
  --needle-depths 2`, which built 522,240 sizes × 2 depths =
  over ONE MILLION cases and sat "working with zero output"
  for 40 minutes building the grid before the first request
  (the (user) killed it; the bench log held one line). The
  corrected load IS the round-198 boundary: d0% completed
  there, d25% crashed.
- The engine-log capture rides (the position-marked method).
- The engines must be BYTE-DIFFERENT only in the store: both
  arms' serve lines recorded; the pristine arm's boot line must
  name NO store (the pages line changes — 13.35→a larger pool
  with bf16 KV... the pristine arm CANNOT serve fp8-on-pages:
  the mode is OURS. The pristine arm serves the UPSTREAM KV
  mode (bf16 pages) at the same CONTEXT=524288 — the A/B
  measures the giant-cell crash, not the KV format; the
  receipt records the arm KV difference explicitly).

## The kill criteria

- Either arm's engine crashes → the receipt carries the
  captured engine log; the attribution lands.
- The pristine arm cannot serve at CONTEXT=524288 with the
  upstream KV mode (a memory/arithmetic refusal) → the refusal
  IS the receipt (the arm names its own limit); the A/B falls
  back to the full-column-on-store-arm read only.
- The bench exits non-zero → the partial records.

## The closest prior instrument

`needlenothink`/`cardbattery` (campaign-20261208-133147 /
-142223): the same restart + capture + needle discipline. The
diff: TWO ARMS in one window (the A/A's dual-arm shape — the
knob138 arm pattern), the load narrowed to the crash boundary
(2 cells), the second arm pristine.

## The alternatives rejected

- The full 20-cell grid on both arms — 6× the cost for the same
  attribution; the two-cell boundary carries it.
- Thinking-off on the arms — the gate is thinking-on; the
  thinking-off variable would confound.
- The engine version as the variable (v1.3.10 vs v1.4.0) — the
  (user) asked about the PATCHES; the version is held at
  v1.4.0 on both arms.
