# Stage brief: knobs2 — the five Tier-A levers + the clock-capped ground

## The question

The round-215 option scan's five env levers — `TF_GLM_GRAPHS`,
`TF_GLM_PREFILL_OVERLAP`, `TF_GLM_MOE_DIRECT`, `TF_GLM_DSA_COLUMNS`,
`TF_CUDA_HOST_WFE` — measured against the adopted config on the
live v1.4.10 engine: which moves decode/prefill, at what bit-safety
cost?

## The value-if-yes

- The scan's hypothesis: decode is our weakest number and GRAPHS
  (the dense engine's default-on graph replay) is the highest-prior
  flip; MOE_DIRECT targets our exact EXL3 expert path. Any lever
  that moves a bench cell beyond the ±5% band WITH the gates held
  becomes the next adoption candidate — the user's call on the flip.
- The BASE cell re-grounds the anchors on the newly clock-capped
  hosts (the Tier C hygiene): the anchors may legitimately move;
  the receipt reads the movement as the cap's effect, not engine
  drift — the same battery, the same engine, the only delta is the
  platform.

## The instruments (the constants, measured before)

- The five levers' doc claims (the tag's environment.md, desk-read):
  overlap/moe-direct claim "the same bytes" — their arms MUST hold
  the witness `80cc3802…` or die (the phase enforces). GRAPHS
  (kernel replay) and DSA_COLUMNS (weight re-sharding) do not claim
  bit-equality — their quality gate is the battery cells + hardmode
  in the receipt.
- `TF_GLM_INDEX_SHARE` must drop to 0 beside GRAPHS (the doc: the
  explicit 1 is refused beside graphs) — the arm stages it so the
  graphs cell measures graphs-and-no-index-share honestly.
- The bench matrix (the `bench_perf` form, client parallel 4) is
  the same instrument every knobs cell has run — the order-matched
  comparison is the BASE cell in the same window.
- The clock cap: the gb10-clock-cap.service on BOTH hosts
  (`-lgc 2200,2200`, armed before this window). Enforcement verifies
  under this window's load: the receipt carries the live clock
  samples; a cap over 2,290 MHz under load = the lock is not
  enforced (the GB10 firmware class) — recorded as data, the
  anchors read the same either way.

## The safety legs

- The boot smoke's witness on every arm (die on the bit-equal
  arms' miss).
- RoCE up on every restart (the roce_state line per cell).
- Hardmode inside the receipt cells as usual; any quality fall
  below 94 kills the arm's candidacy (the value gate: a lever that
  buys speed with quality is not a win).

## The kill criterion

- A serve refusal on any arm dies the window with the log tail in
  the receipt (the standing pattern).
- The bit-equal arms' witness miss dies the arm.
- A hardmode drop below 94 voids that arm's candidacy — recorded,
  the arm's perf numbers stand as data.

## The cost

One window (~75 min: 6 cells × the restart + the bench matrix).
Production untouched — the window flow's own stop/start around it.
