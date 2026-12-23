# Stage brief: giant4val — the four-giant-window legs + the decode
# re-ground on the live v1.4.9 engine

## The question

Two perf-plan fronts close on ONE window against the qualified v1.4.9
serve (the adopted config: the 6 GiB store, the compression default):

- **(a3) the 4th giant window's value read**: the pool crossed to
  "enough for 4" at the 524,288 window (the dead-source cleanup freed
  1.84 GiB). Does the four-giant-window shape hold content-safe —
  four ~250K-token states resident, four concurrent resume+decode
  turns, no cross-contamination, no pool refusals?
- **(a) the L2-hints decode re-ground**: the #11121 vectorized L2
  eviction hints ride upstream-native since v1.4.8. The steady-state
  decode instruments measure the live engine's decode rate vs the
  last order-matched cell (the v1.4.8 cardbattery's d0 c1 tg 54.9)
  — the anchors re-date ONLY beyond the ±5% order-matched band.

## The value-if-yes

- (a3): the user-visible capacity claim becomes RECEIPTED — four
  giant sessions resident and serving concurrently, the pool
  accounting from the metrics (the round-211 instrument form).
- (a): the decode row re-dates on the live engine if the instruments
  move beyond the band; the L2-hints item's effect on our decode
  shape lands as data either way.

## The instruments (the desk-measured constants, before)

- **The round-197 policy HELD by construction**: the four giant
  prefills run SEQUENTIALLY (the round-197 crash was two CONCURRENT
  ~288K prefills killing both ranks); the concurrent legs are
  RESUMES+decode — each turn-2 resumes a kept state and decodes, no
  concurrent prefill storm anywhere in the shape.
- **The state-size constant**: 247,808 pool tokens per ~250K state
  (the v149store receipt, round 211 cont. 3) — four states ≈ 991,232
  pool tokens ≈ 1,936 pages of the 4,100-page pool. The pool has
  room; the FOURTH state's keep-vs-evict is the store-budget finding
  the receipt reads honestly (the store's 6 GiB holds ~3.5 states by
  the same arithmetic — if the engine evicts state 1 when state 4
  lands, window 1's turn-2 re-prefills and the ttft leg exposes it).
- **The content-safety check**: four conversations carry four
  DISTINCT manifest ids (FOUNDARY-74213, GRANARY-31899, BEACON-55201,
  AQUEDUCT-80864 — noun stems absent from the shared fill vocabulary;
  the number suffixes exceed the fill's 0-96 range, no collision) —
  each concurrent reply must carry its OWN id and NONE of the other
  three.
- **The decode instruments**: the steady-state solo probe
  (max_tokens 2048, the long-generation form — the AGENTS.md gotcha:
  NOT the bench tg128) at d0; the at-depth decode rides the four
  turn-2s' completion rates (~250K context). The comparison target:
  the v1.4.8 cardbattery's d0 c1 tg 54.9 (the last same-shape cell).
- **The metrics form**: the settle-polled kv_pool_reclaimable gauge
  (the round-211 instrument; the wrapper carries the auth — no own
  header, the round-211-cont. 2 lesson).

## The safety legs

- The greedy witness `80cc3802…` at boot (the phase carries it).
- The value pair: the turn-2 resume < ~30 s per window.
- The content-safety across the four concurrent replies.

## The kill criterion

Any §-safety miss KILLS the re-dating; the anchors stand. A
content-safety failure in the concurrent legs is a FINDING (the
capacity claim narrows to what the receipt shows), not a regression —
the receipt records it either way. The decode movement inside the
band re-dates nothing.

## The cost

One window (~20 min): the restart + four sequential prefills
(~11 min) + the concurrent legs + the decode probe. Production never
touched — the window flow's own stop/start around it.
