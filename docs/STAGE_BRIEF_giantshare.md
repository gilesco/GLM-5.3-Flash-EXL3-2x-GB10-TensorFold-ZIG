# STAGE BRIEF — giantshare: the kept-state-lifecycle A/B on the
# giant-cell d50 boundary

## The question

The attribution matrix now says the actor is the fp8-pages kept-state
lifecycle, not the RoCE collective (the round-202-cont-10 receipt:
RoCE-off persisted at the identical d50 boundary — same 432,118-token
crash, same store progression 844→1684, same sticky-700). The
lifecycle has two selectable shapes:

- **Shared-page mode** (`TF_KV_SHARE=16`, production's mode): a kept
  state's prefix pages stay BOUND in the pool (`share_pages` — the
  next cell's prefill adopts/`cover`s pool pages directly; the store
  column in the idle lines grows 844 pages a cell).
- **Copy-out mode** (`TF_KV_SHARE` unset): a kept state's rows are
  COPIED out to a separate store and the pool pages are FREED back
  (the `dropBlob` path; the store column stays 0 and free returns
  up after each cell).

Which shape carries the fault? The fault fires on the SECOND-or-later
~432K prefill with accumulated kept states — the boundary shifts one
cell later on a fresher store (round 199). A stale-state interaction
with the page lifecycle is exactly the 006-selist-fix class
(bit-clean while pages allocate in order; corrupting once they
recycle).

## The value-if-yes

- **Copy-out arm runs the column clean (5/5)**: the shared-page
  adoption path is the actor — the fix targets the pool page
  adopt/cover path under the fp8-pages marriage. The trade: copy-out
  mode's resume cost (the round-123 serialization) — the fix design
  then weighs a targeted shared-page repair vs the mode trade.
- **Copy-out arm faults at d50 too**: the actor is BELOW the mode
  split — the fp8-pages page path itself (the E4M3 page bytes) under
  giant prefills, independent of the kept-state lifecycle shape.
  The next instrument narrows to the page bytes (the snapshot
  capture/restore vs the live prefill read).
- **The copy-out arm faults EARLIER or LATER**: the lifecycle
  participates but the page path does too — the fix design combines.

## The arms

- **Arm 1 (share16)**: the promoted config verbatim (`KV_CACHE=fp8
  CONTEXT=524288 PARALLEL=4 TF_GLM_GATHER_POST=0
  TF_GLM_SHARED_EXPERT=0`, TF_KV_SHARE=16 the default) — the fault
  must reproduce (it is 6-for-6 now across the campaigns).
- **Arm 2 (copyout)**: the same config + `TF_KV_SHARE=` EMPTY
  (kv_prompts.zig:148 — unset/empty/whitespace keeps COPIES, the
  pre-133 mode; the host store serves resumes). The arm-check: the
  container env must show `TF_KV_SHARE` ABSENT (the ${VAR-default}
  form forwards unset as unset) — the arm's engine lines must show
  the store column STAYING 0 and free RETURNING UP between cells
  (the arm-distinctness observable, verified live from the phase).

## The instrument

The needle522ab load: the 522K column at all five depths
(`--needle-lengths 1 --needle-depths 5`, parallel 1, seed 42). The
fault boundary: d50% (the second ~432K prefill).

## The stage brief's instrument assumptions — measured, not assumed

- **TF_KV_SHARE reaches both ranks**: the widened regex (the
  round-202-cont-9 fix) forwards `TF_KV_*` suffixed names natively;
  the knob is EXPORTED in config.sh (`export TF_KV_SHARE=`), so the
  empty-arm restart's `TF_KV_SHARE=` pair reaches the container env
  as an empty value — the engine's `given(.TF_KV_SHARE)` reads
  empty/whitespace as copies (kv_prompts.zig:148 and its test).
- **The copy mode works at 524288**: the round-133-cont-74 receipts
  ran the store's OWN kvshare2 window with the host store's
  cascade-eviction receipts; the pool's one-at-524288 guarantee is
  documented in the config comment (the store reserves 1025 pages
  under share mode; under copy mode those pages stay in the pool).
- **The d50 boundary is the fault's stage**: 6-for-6 now (the
  round-202-cont-10 receipt names the count).

## The cost

One window: two serves (~90 s each) + two needle522ab loads (~13 min
each at the d50 crash boundary; a clean arm runs ~25 min for all
five cells). No fingerprint change (the store is the qualified one;
TF_KV_SHARE is an env knob).

## The kill criterion

Arm 1 runs clean (the fault does NOT reproduce): the arm is void —
the window re-verifies arm 1 alone before any reading.

## The receipt

`results/<campaign>/41-giantshare.md` — both arms' bench exits, both
ranks' engine logs, the arm-distinctness observable (the store
column's behavior per arm), the verdict: the actor is the shared-page
lifecycle / the fp8 page path below the mode split / both.
