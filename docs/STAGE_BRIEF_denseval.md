# STAGE BRIEF — denseval: the EAQ Dense v3 pack measured on the testing
# line (the (user) decision: MEASURE-ONLY, 2026-12-10)

## The decision this implements

The (user) picked **measure-only** from
docs/DECISION_EAQ-dense-v3.md: stage the checkpoint + the engine
capability on the TESTING line only, run the quality/perf battery,
and read the deltas — the promotion decision comes after, with OUR
receipts on OUR shape. The witness re-cuts and the anchors re-ground
ONLY if promoted. Production is untouched throughout.

## The question

Does the EAQ Dense v3 pack (the sequential-calibration
dense-projection quantizer: 119 ungrouped dense projections at 8 bpw,
197 grouped experts at 6) move the quality bar and what does it cost
in speed and memory at our serving shape?

## The two pieces (both desk-checked)

1. **The engine capability** — upstream PR #6249 (OPEN, still
   needs-changes as of 2026-12-07): opt-in `TF_GLM_DENSE_EXL3`
   (a `:`-separated safetensors path list) with pfdense prefill and
   group5 decode. **Bit-inert when unset** (the PR's own contract:
   an exact no-op — the BF16 dense path untouched). The v1.4.2 tag
   does NOT carry it (the greps at the tag: no
   cuda_dense_exl3.zig in the tree) — the PR is stacked on main at
   `1e03fe9e` with the branch tip `60de287a` (2026-12-07), carrying
   the Synthena review fixes (the two BLOCKERs addressed, the
   lane-cost key preserved when unset, the non-EXL3-pack warning).
   The staging: the PR branch composes as a STORE MEMBER (a new
   patch) on the v1.4.2 pin — the same class as every store member
   before it.
2. **The checkpoint** — `BobAIDigger/GLM-5.3-Flash-Dense-EXL3-K6-TensorFold`
   (HF, MIT licensed): **6.26 GiB total** (dense-exl3-eaq-v3
   5.668 GiB + dense-exl3-lmhead-eaq-v3 0.591 GiB + the metrics and
   the quantizer script). It is a DENSE ADD-ON pack, NOT a full
   checkpoint: the base model stays our TR3-4bpw reshard; the pack
   overrides the dense projections at load. The #6249 contract:
   projections absent from the pack fall back cleanly to stock
   BF16/glm_mm — the pack REPLACES the dense linears' storage.
   The ~11.1 GiB/rank saving vs BF16 dense means the pool GROWS
   (~22 GiB across TP=2) — the memory trade is IN OUR FAVOR vs the
   decision brief's worry.

## The arms (order-matched, the round-161 indexsplitval template)

default(1) → DENSE-ON (`TF_GLM_DENSE_EXL3=<pack path>` + the store
+ the pack member) → default(2), each arm:
- the greedy witness: **expected to MOVE on the ON arm** (the
  checkpoint bits change legitimately — this is the checkpoint-swap
  class, the round-132 precedent; the two bracket arms must AGREE
  with each other at `80cc3802…`);
- the steady-state decode bracket (2048 tokens, wall incl. prefill);
- the hardmode battery (the v3.2.0 frame) — the QUALITY witness;
- the needle grid (20/20 at 100% must hold — the depth instrument);
- the §2 content gates + the vision suite (4/4);
- the load wall + the pool row (the memory gain: expect ~+2.7K
  pages free at 512K×4 vs the 4,100 whole-pool row).

## The value-if-yes

- **Hardmode ≥ 94** (the standing bar) with the needle grid intact:
  the quality lever is real at our shape — the promotion question
  fronts the user with the decode/TTFT costs priced.
- **Hardmode < 94** or the needle grid degraded: the quality
  lever does NOT reach the bar — close WITHOUT promotion; the
  measurement is the receipt.

## The kill criteria

- Any §2 gate FAIL on the ON arm: kill (the PR composes unsound).
- The needle grid loses a cell at 524,288: kill (the depth fact
  is the line's foundation).
- The greedy bracket arms DISAGREE: kill (the off arm must stay
  bit-identical to the standing serve).
- The engine refuses the pack compose (a compile gate or an
  admission refusal): a receipt, not a failure — the staging
  attempt ends, the finding is recorded.

## The desk-calibrated constants (measured before the window)

- The bracket arms' witness: `80cc3802…` (the standing reference,
  the v142val + every battery since).
- The steady-state arm spread: 73.1/75.9 (the v142val bracket —
  the ±5% band absorbs it).
- The pack's load-path size: 6.26 GiB over the wire, ~5.7 GiB the
  main file — the download is the staging's slowest step; the
  SHA256SUMS file in the repo is the byte-verify witness (the
  ranks' own digest cross-check catches a corrupt file).
- The PR branch tip: `60de287a` (2026-12-07) — the compose
  re-anchors it onto the v1.4.2 pin `4781e283`; the compile gate
  covers the final tree in the staging sitting (the round-191
  lesson).

## The safety net

- MEASURE-ONLY: the testing port 8001 throughout; production's
  8000 untouched; no anchors row moves; the witness re-cuts ONLY
  on the ON arm and only as the receipt's fact.
- The pack is MIT; the base checkpoint's own terms (ShapleyMCG 1.0,
  attribution asked) still bind the serve — the pack adds no new
  license surface.
- The PR is opt-in and bit-inert when unset — the OFF arms are the
  standing config byte-for-byte.

## The closest prior instrument

The round-132 checkpoint swap (the TR3-4bpw adoption): the hardmode
bar as the quality witness, the value bracket for the cost side,
the (user) promotion decision after. The round-161 indexsplitval
bracket is the arm template; the v142val battery is the gate set.
