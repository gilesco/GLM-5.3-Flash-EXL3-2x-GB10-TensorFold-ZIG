# STAGE BRIEF — opval (TF_GLM_OVERLAP_PIECES 2/3/6)

## The question

Does the prompt-chunk exchange granularity (the piece count behind
`TF_GLM_OVERLAP_PIECES`) move the prefill/decode cells beyond the
±5% band on the GRAPHS ground — and in which direction?

## Why this knob and no other

The round-220 cont. knob scan adjudicated the engine's full env
surface against the measured history (docs/KNOB_SCAN_20261227.md):
every other live-sounding knob is measured-closed, structurally dead
on this line (WIDE_EXPERT_TILE NVFP4-gated; PREFILL_REDUCE=bi
four-rank; the TENSORFOLD_PREFILL_* family on the lane-host
scheduler), or diagnostic. OVERLAP_PIECES is the one survivor with a
real mechanism AND a measured target: the clean anatomy puts the
side-stream waits at 34% of a prompt pass and the exchange group at
13% — the piece count is the granularity of exactly that overlap.

The round-152 triage classed it "already-on upstream default" — but
that triage predates both the clean anatomy and the GRAPHS adoption;
the piece-count optimum may have moved. That re-open is this brief's
reason to exist.

## The value-if-yes

A user-visible cell moves beyond the ±5% same-window band with the
order-matched BASE arms bracketing. The prize: prefill — the
exchange/wait buckets are 47% of a 2,035-row pass combined; a 10%
bucket move is ~4-5% whole-prefill.

## The cost

Three restarts + the bench matrix per arm (the bench cells are
minutes each) + one BASE-last repeat for the order-drift bracket.
No re-prepare: the knob is env-only (the TF_GLM_ prefix forwards;
the fingerprint does not move — no image rebuild). Expected wall:
~60-90 min.

## The instruments

- **The arm witness**: the container env's `TF_GLM_OVERLAP_PIECES=`
  line per arm (the round-204 rule: the container env is the truth).
- **The value cells**: the bench matrix per arm (the standing
  bench_perf cells — pp/tg at d0/d4096/d8192, the concurrency cells).
- **The order bracket**: BASE-first and BASE-last (both pieces=3);
  their spread IS the order-drift band for this window.
- **The boot witness recorded per arm** (not gated — see below).

## The bit-safety note

The piece count re-cuts the row-split exchange boundaries; a moved
greedy sha is a RECEIPT (the reduce order changed), not a void. The
quality leg is the battery cells + the arm spread, stated here so
the receipt reads it honestly. The boot witness is recorded per arm
for the record.

## The kill criterion

Both flips inside the BASE bracket's band (the knob does nothing
visible) → the lever records its flat and the question closes, as
knobcsval did.

## The closest prior instrument

The knobs2 phase (the round-215 battery): the same k2_cell form —
timed restart + the bench matrix per arm — minus the five-lever loop;
this is one knob, three values, order-matched. The knobcsval phase
contributes the BASE-bracket (the order-drift ground).

## The arms

- BASE-first / BASE-last: pieces=3 (the engine default), the
  adopted config otherwise.
- pieces2: TF_GLM_OVERLAP_PIECES=2 (fewer, bigger pieces — less
  exchange overhead, longer wait chains).
- pieces6: TF_GLM_OVERLAP_PIECES=6 (more, smaller pieces — finer
  overlap, more event churn).

max_pieces is 16 and row_step is 128 (cuda_forward_pieces.zig), so
6 pieces of 2,048 rows = ~342 rows/piece — legal.
