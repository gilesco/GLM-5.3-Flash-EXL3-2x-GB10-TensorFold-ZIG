# The stage brief — cardbattery: the standing full-performance-card
# battery (the (user) 2026-12-08 request)

## The question

Can the line produce the full performance card — the bench's own
pipeline end to end, the LONG perf grid + hardmode + the needle
WITH the 510K column — under the concurrency policy the (user)
set (hardmode at parallel 2 for the wall speed and the
cross-session read; the needle at parallel 1, never concurrent
long prefills), and is the workflow captured as the standing
reference for future runs?

## The value-if-yes

- The README's headline card re-renders on the promoted v1.4.0
  engine from ONE window: perf-long + hardmode from the battery,
  the needle (all four lengths INCLUDING the 522K column) from
  the parallel-1 run, stitched by `card --run ... --run ...`
  (desk-proven: the stitch renders every panel, no
  NOT-MEASURED sections).
- The 522K column gets its first SAFE read (parallel 1 — the
  crash cohort was two concurrent ~288K prefills; sequential
  cells up to 288K completed fine). If the column still fails
  request-level at parallel 1, the receipt names the failure
  mode with the engine logs captured; the 348K gate stands
  either way (the (user) ruling holds).
- The workflow becomes a standing phase (`cardbattery`), the
  reference every future card re-render follows.

## The cost

One window, ~90 min: the battery ~40 min (hardmode ~20 + the
long grid ~15 + the restart), the needle parallel-1 ~50 min
(20 cells sequential; the five 522K cells ~390 s each dominate).
Production never touched.

## The instruments (the constants desk-measured, before)

- The stitch: `card --run A --run B` — desk-proven against the
  stored A/A runs; SESSION and --run are mutually exclusive;
  --run is repeatable; the perf samples ride inside the scored
  run's row (the artifacts doc), so TWO run ids cover every
  panel.
- The concurrency policy (the (user), round 197): hardmode
  parallel 2; needle parallel 1. One invocation carries one
  --parallel, hence the two-session split.
- The needle runs THINKING-ON (the gate is a thinking-on
  receipt; --no-think stays a diagnostic — the round-196
  brief's rule).
- The engine-log capture rides the needle section (the
  position-marked method — it made the round-197 crash
  attribution possible).
- The version gate accepts the 3.2.x class (the 3.2.1.dev4
  build is current on the head).
- Scope note: the accuracy plugins (--gsm8k --mmlu --mmlu-pro
  --ifeval) are DELIBERATELY out — the (user) asked for the
  PERFORMANCE card + the needle; the knowledge panels are a
  separate question (the card's tip names them for a future
  window; ~1,700 questions would double this window's cost).

## The kill criteria

- The battery exits non-zero → the receipt records the partial;
  the card renders from what landed; no re-dating from a
  partial.
- The engine crashes again (any CUDA error in the captured log)
  → the window dies, the receipt carries the capture, the
  concurrency policy is re-examined before any retry.
- The 522K column errors request-level at parallel 1 → the
  receipt records it; the gate stays at 348K; the question
  closes with the engine-side difference named.

## The closest prior instrument

`stdmetrics` (campaign-20261208-084415 + the A/A 100900): the
same restart discipline, the same long grid, the same storage +
card path — the diff: the needle moves to its own parallel-1
run (the round-197 crash's lesson), the card stitches from both
sessions (the desk-proven --run form), and the phase is STANDING
(the card battery re-runs on demand; FORCE=1 re-runs it).

## The alternatives rejected

- ONE invocation carrying everything at parallel 2 — the
  round-197 crash's exact shape; refused.
- ONE invocation at parallel 1 for everything — doubles the
  hardmode wall for no read (the hardmode scenarios are short;
  their parallel-2 speedup is the (user)'s own framing).
- The accuracy plugins in this window — the scope note above.
