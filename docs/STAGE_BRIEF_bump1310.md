# The stage brief — the fifteenth bump: v1.3.8 → v1.3.10 (two releases in one rebase)

## The question

Does v1.3.10 (`45aae07be`, 655 commits past our v1.3.8 pin) + the
re-anchored 17-member store serve the promoted config bit-exactly —
and what do the two releases carry for our line?

## The value-if-yes

- The line stays current with upstream; every bump kept the quality
  gate green (the witness `80cc3802…` across thirteen bumps).
- `TF_GLM_GRAPHS=1` (#2279) arrives — the PERF_PLAN's longest-waited
  gated item (verify windows replayed as CUDA graphs, same replies as
  eager). The value bracket measures the next step after the bump
  qualifies.
- `TF_LOAD_PREFETCH` takes only a rank's contiguous part (#5455) —
  the loading wall's candidate (89 s today).
- `TF_KV_PAGE_DISK=1` — prompt pages persist to disk per page (the
  cross-restart COLD resume candidate).
- #4698 (the vocabulary gathered once when every verify window
  samples) + #4665 (the unused probability output not written) —
  small decode wins, same tokens.

## The release content (the CHANGELOG read end-to-end)

- **1.3.10**: the Qwen4-Ultra pack announcement + w4a8 tiles
  (TF_QWEN_INT8_TILES, not our family), the video contract (#6305),
  compile-kernels-all (#5668). Nothing ours.
- **1.3.9**: the GLM-on-CUDA items above; Qwen4/MoE day-0 support;
  the prompt-cache disk pages; the #6031 nearer-opener tool-parse fix;
  the engine API's rank-secret gate discipline. Our family: the
  items listed in the value section.
- **The expected headlines re-checked against the changelog**:
  #2843's grouped-experts decode-grid fix LANDED IN 1.2.8 (already in
  our line); #2856 was desk-adjudicated dead on our line (the EXL3
  pairing cannot engage); #3064's paged FP8 KV did not land as such —
  the release carries TF_KV_PAGE_DISK instead (a different, opt-in
  mechanism). The #5679 restore knobs STAY — no upstream repair of
  the shared-expert overlap order landed; the −3.6% decode cost
  persists.

## The staging state (this sitting)

- The compose: the composed v1.3.8 ground (rebuilt: pristine
  fb00ac31 + the active 17) merged with v1.3.10 — 4 conflict unions
  resolved (the registry joins, the engine init line, verifyShared
  via the upstream module carrying our absorb_mma/moe_fuse splice,
  load_ahead keeping the direct branch beside the per-rank prefetch,
  tool_parse carrying the #6031 guards over our envelopeCloser).
- The store re-gen: the four drifted members re-cut
  (001-absorb-mma + the verify module, 003-fp8-pages, 008-loaddirect,
  010-tools256), the rest verbatim/markers; **the round-trip gate
  GREEN: pristine v1.3.10 + the store = the composed tree, 0 diffs**.
- The pin flipped (45aae07be, 40 chars); the fingerprint (pin +
  store hash) moves the prepare — the rebuild is running.

## The battery

`v1310val` (the v138cand shape re-dated): the witness `80cc3802…`
IDENTICAL, the §2 gates, hardmode on the v3.2.0 frame, the vision
4/4, the walls, the value bracket.

## The kill criteria

- ANY gate FAIL → the pin holds at v1.3.8; the receipt names the gate.
- The witness DIFFERENT → the pin holds; the bisect protocol (the
  round-177 matrix shape) arms before any second window.
- The build refuses the store (a drifted anchor the compose missed)
  → the window dies before the bench; the receipt carries the
  builder's output.

## The closest prior instrument

The v138cand battery (campaign-20261202-141357): the same §2 gates +
hardmode + vision + walls + the value bracket, run on the re-anchored
store. The diff: the engine is 655 commits ahead and the hardmode
frame is v3.2.0 (no cross-compare with the v3.1.0 chain).
