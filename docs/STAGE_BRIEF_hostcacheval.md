# STAGE BRIEF — hostcacheval (the giant-context resume fix)

## The question

Does funding the copy-out store with `TF_GLM_HOST_CACHE=1` +
`--prompt-cache-gib 4` restore the giant-context resume (a 250k+
session's next turn served from the kept state instead of a full
re-prefill) WITHOUT regressing the d50 giant-cell safety the
cont-16 ruling bought?

## Why now

- The user confirms the pain is real and directs the fix ASAP
  ("the stick in the mud"): sessions at 250k+ lose context
  entirely and re-prefill from zero.
- The mechanism is pinned: the cont-16 flip (round 202 cont. 16,
  2026-12-09) moved production to the copy-out store, whose
  kept-states budget is the device leftover (~0.3 GiB with the
  DFlash2 drafter resident — the serve line: 14.7 GiB left vs
  sharequal's 17.9 without the drafter). A 250k state is ~1.9 GiB
  (measured 7843 bytes/token; the engine's own refusal: "kept
  nothing at 272384 tokens: 2040 MiB passes the 294 MiB budget").
  Every giant keep refuses; the pool releases between requests.
- The #2699 "cacheless standing" verdict is invalidated by the
  cont-16 flip: it measured keep-value under the shared-page
  store, whose page-cache resume no longer exists. New ground.

## The value-if-yes

A user-visible number: a 250k session's second-turn TTFT drops
from the full re-prefill (minutes-class) to the host copy-back
cost. The receipt's delta (arm A standing vs arm B funded) is the
number the user feels. Production flips the same day if the
gates hold.

## The desk-verified semantics (v1.4.2, read from source)

- `TF_GLM_HOST_CACHE=1` sets `host_snaps` (cuda_native.zig:401 via
  `snapshots.pages.onHost()`, cuda_snapshot_pages.zig:13).
- `placeHost()` (cuda_kv_pool.zig:137): host placement engages
  when the wanted cache does not fit the device plan. With the
  DFlash2 drafter resident, the device leftover is ~0.3 GiB, so
  an explicit 4 GiB CANNOT fit device-side — the host placement
  genuinely engages (this is why the flag PAIR, not the flag
  alone).
- The host store's cost model (the kv-pool tests): a host cache
  spends NO device snapshot slots and NO copied-row budget — zero
  device-room cost; the budget is pinned host RAM
  (`HostBuffer.allocMapped`, funded by --prompt-cache-gib).
- Head RAM: 121 GB total, 12 GB available. A 4 GiB pin is safe.

## The instrument: the closest prior instrument and the diff

The closest prior is the sharequal battery
(campaign-20261209-104616, the round-202-cont-15 receipt): it
measured the copy-out resume at the SMALL shape (3719-token
states; the volley aggregate 4.54 s vs the shared-page 7.41 s)
and proved the funded copy-out resume beats the shared-page
aggregate when the store has room. THIS phase differs in the
shape under test: the GIANT state (~250k tokens, ~1.9 GiB) —
the cell sharequal never measured — plus the d50-safety read
(the needle's 522K column) that the cont-16 ruling demands
before any production flip.

## The arms

- **Arm A** (the baseline): production's exact standing config
  (DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288
  PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0
  TF_KV_SHARE=). Expected: the giant keep REFUSED (the engine's
  own log line), turn 2 re-prefills. This is the complaint
  reproduced as a number.
- **Arm B** (the candidate): the same + `TF_GLM_HOST_CACHE=1` +
  `PROMPT_CACHE_GIB=4`. Expected: the giant state KEEPS; turn 2
  resumes from the kept state.

The arms' distinguishing input is the env pair itself, asserted
from each arm's serve line + the container env check (the
startup line names the placement and the budget). The request
inputs are byte-identical across the arms (the same built
conversation file) — the configs are the delta.

## The value cells

A planted-token conversation at ~250k tokens:
- turn 1 (cold): full prefill; the answer names the planted
  token `warehouse-74213`.
- turn 2: the SAME prefix re-sent with the resume question —
  the TTFT is the value number; the answer must still name the
  token (the resume must not lose context).
- The engine's own keep/resume lines are captured between the
  turns (kept / refused / hits / resumed-at).

## The safety gates (the cont-16 ruling's bar)

- hardmode >= 94 on arm B (the standing quality bar).
- The needle gate: the 348K column 15/15 AND the 522K column
  intact (the d50 giant-cell class must not return).
- The boot witness `80cc3802…` IDENTICAL on both arms (the
  OFF/baseline arm must reproduce the standing witness; arm B's
  ON state must too — the host cache is a store-mode change, not
  a compute change, so the greedy content must stay identical).

## The cost

One window: ~70 min (two serves ~85 s each, two giant turn
pairs, the battery ~25 min, the needle ~30 min). Production
stops once; the window flow restores it on every exit path.

## The alternatives rejected

- `TF_KV_SHARE=1` revert: the d50 crash class, 7-for-7. Dead.
- The device store alone (`--prompt-cache-gib 4` without the
  host flag): cannot fit beside the DFlash2 drafter (~0.3 GiB
  device leftover) — the plan refuses or starves the drafter.
- Reverting DFlash2 to fund the device cache: trades the draft
  speedup (the promoted decode win) for the resume; the host
  store buys the resume at zero device cost and keeps DFlash2.

## The kill criterion

The window is voided if: the arm-B serve refuses to come up
with the flag pair; the giant keep still refuses on arm B
(the mechanism is wrong); or the d50/522K column regresses
(the crash safety is not negotiable — the cont-16 ruling
stands and the fix path closes).

## The promotion path (after the receipt)

If the value lands and the gates hold: set the flag pair in
the promoted repo's config (PROMPT_CACHE_GIB=4 +
TF_GLM_HOST_CACHE=1 exported), restart production through its
own scripts, verify the giant keep on the live port 8000 logs,
record the flip in LAUNCH.md + DELTAS.md with the receipt
cited. No anchors move from this window itself.
