# Stage brief: v149perf — the v1.4.9 live-engine measurement window

## The question

Three perf-plan fronts close on ONE window against the qualified
v1.4.9 engine (the production config's twin on the testing port):

- **(a) the #11121 L2 eviction hints' decode read** — landed
  upstream-native in v1.4.8; the steady-state decode instruments
  measure whether the hints move our decode shape vs the v1.4.4-era
  anchors.
- **(a3) the 4th giant window's value read** — the pool crossed to
  "enough for 4" on v1.4.9; the concurrency legs measure whether the
  4th concurrent 524K window holds the content gates and what it
  costs the pool.
- **(a4) the compression-flip state-size read** — v1.4.9 flipped
  TF_KV_COMPRESS_LOSSLESS to default-OFF; the value-pair state-size
  witness (the widened capture) measures the store's MiB-per-giant-
  state against the v1.4.8 compression-ON receipts (pcs6val: 2 states
  at 3476 MiB).

## The value-if-yes

- (a): the decode anchors re-ground on the live engine — the chart's
  decode row re-dates ONLY if the instruments move beyond the ±5%
  order-matched band.
- (a3): the 4-window concurrency shape verified content-safe — the
  user-visible capacity claim becomes receipted.
- (a4): the compression flip's store cost receipted — if the
  uncompressed states are materially larger (the pcs6val 2-state
  3476 MiB was compression-ON), the 6 GiB funding decision may need
  re-visiting; if not, the flip is free.

## The cost

One window (~60-75 min): the standing restart on the promoted config,
then the decode instruments (the steady-state probes), the 4-window
concurrency legs (the g4 shape at 524K depth — the round-197 policy:
never concurrent long prefills; the legs use the draft-free shape),
and the value pair with the widened state-size capture. Production
never touched — the window flow's own stop/start around it.

## The instruments (the constants measured on the desk, before)

- The decode instruments: the standing steady-state shape (the
  max_tokens 2048 long-generation probe; NOT the bench tg128 — the
  AGENTS.md gotcha: prefill pollutes short generations at depth).
- The order-matched band: ±5% per window (the c4 drift map's
  rule) — the decode row re-dates only on an order-matched same-window
  comparison against the v1.4.9 battery's own readings.
- The state-size witness: the widened capture (tail -16, the
  round-209 fix) — the kept-state MiB counts land IN the receipt.
- The 4-window legs: the g4 concurrent=solo content gate at the full
  524K depth (the arm-distinctness: 4 windows vs 1; the pool's
  enough-for-4 line is the precondition witness).

## The safety legs

- The greedy witness `80cc3802…` on the same-bits arms.
- Hardmode >= 94 if the window's spare capacity allows (the §2 bar).
- The value pair's turn-2 < ~30 s (the standing bar).

## The kill criterion

Any §-safety miss KILLS the re-dating; the anchors stand. A decode
movement inside the band re-dates nothing. The 4-window legs failing
content-safety is a FINDING (the pool's enough-for-4 claim narrows),
not a regression — the receipt records it either way.
