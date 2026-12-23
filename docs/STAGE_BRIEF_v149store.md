# Stage brief: v149store — the compression-flip state-size A/B on the
# v1.4.9 serve (the metrics-scraping instrument)

## The question

v1.4.9 flipped TF_KV_COMPRESS_LOSSLESS to default-OFF. The pcs6val
adoption's state-size facts (a 249,752-token state = 1,738 MiB) were
measured on v1.4.8 with compression ON. What does the SAME state cost
with compression OFF — and does the 6 GiB funding still hold ~3 giant
states?

## The value-if-yes

- The state-size fact re-ground on the live engine: the MiB per
  giant state OFF vs the pcs6val ON receipt (7.13 KiB/token is the ON
  anchor).
- The 6 GiB funding verdict re-derived: N giant states kept OFF.
- If the uncompressed states are materially larger, the user's
  adoption decision re-visits (the store cap vs the state cost); if
  equal-ish, the flip is free and the adoption stands.

## The instrument (the desk-calibrated constants, before)

- **The metrics-scraping form** (the round-209 lesson: v1.4.9's
  dead-source cleanup REMOVED the `prompt cache:` log lines — the
  live v1.4.9 engine exposes the store as metrics instead):
  `tensorfold:kv_pool_reclaimable_tokens` (the store-held pages)
  before vs after keeping one planted giant state — the DELTA is the
  state's page cost, order-matched on one serve.
- The page arithmetic: the pool's 512-row pages; the store-held
  tokens ÷ 512 × the page bytes (the serve line's page-GiB figure
  carries the denominator — measured, not assumed).
- The planted conversation: the hostcacheval builder byte-identical
  (the ~249,752-token state; the engine's usage.prompt_tokens is the
  size witness).
- The knob arm: TF_KV_COMPRESS_LOSSLESS=1 as the second arm — the
  same serve, the env flip, the SAME instrument: the delta per state
  ON vs OFF on one v1.4.9 engine. This is the direct A/B the
  round-209 receipt could not deliver.

## The arms

- **Arm A (the v1.4.9 default)**: compression OFF (the release
  default). Keep one planted giant state; read the store-page delta.
- **Arm B (the v1.4.8 behavior)**: TF_KV_COMPRESS_LOSSLESS=1. Same
  shape, same read. The delta between the arms IS the compression
  effect on the store.

## The value legs

- The turn-2 resume value on BOTH arms (< ~30 s; the standing bar).
- The arm-distinctness: the env witnessed in rank-0's container env
  (the round-202-cont-44 form).
- The g3 shape's content gate rides (resumed=fresh).

## The cost

One window (~35 min): two arm restarts + one planted conversation
each + the metric reads. Production never touched.

## The kill criterion

Not a gate window — a measurement. The receipts feed the 6 GiB
adoption's re-derivation; the user's decision re-opens only if the
OFF-arm states exceed the store's budget materially (the
prompt_cache_budget_bytes gauge carries the engine's own plan).
