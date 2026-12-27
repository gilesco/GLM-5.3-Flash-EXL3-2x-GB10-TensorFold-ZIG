# Stage brief: prefillprof — the prefill wall's anatomy on the current engine

## The question

Where does a prompt pass's GPU time actually go on the v1.5.0
engine + the regen store + the GRAPHS adoption? The October prof
receipt (campaign-20261023-145449) measured a 2048-row chunk at
1,892 gpu ms — router 910 + routed 793 (90% MoE) — but that
anchor is STALE: it predates the router-MMA kernels
(`glm_router_mma.cuh`), our 012-zmoe-fuse member's fused select,
and v1.5.0's GLM-CUDA refactor. Every prefill decision needs the
CURRENT anatomy.

## The value-if-yes

- The section split names the target: if `routed` still dominates,
  the expert-path batching (the upstream conversation, the
  Mia-1210's per-codebook kernels) is the port; if `router` now
  dominates, the top-k select path is; if attention grew with the
  graphs adoption, that's a finding.
- The prefill rate on the current engine re-grounds the anchor:
  the standing ~1,500-1,600 tok/s measured pre-v1.5.0; the
  streaming-loader + host-SIMD wave (#11845/#12150/#12135) may
  have moved the host side.
- The d0-c4 aggregate-decode shape re-checks on the GRAPHS
  adoption (the knobs2 receipt showed the c2/c4 cells +27/+20/+30
  — the prof phase's c4 leg confirms at the section level).

## The instruments

- The prof phase (the standing form, TF_GLM_PROF=1): the d0/d4096
  solo+c4 legs, the section averages from both ranks' logs.
- The prefill-specific leg: the prof receipt's per-chunk anatomy
  comes from the prompt passes' sections — the router/routed/dense
  split per 2048-row chunk. The GRAPHS env rides (the adopted
  mode; the receipts compare against it).
- The witness `80cc3802…` at boot (the standing pack; the
  bit-safety leg).
- The comparison targets: the October receipt's 910/793 split
  (the section move), the standing ~1,539 tok/s d0 prefill (the
  knobs2 BASE cell), the aggregate-decode shape.

## The safety legs

- The § gates are NOT in this window (it's an anatomy read, not a
  qualification); the witness + the boot smoke ride as usual.
- The prof section capture is read-only instrumentation.

## The kill criterion

- A serve refusal dies the window with the log tail in the receipt.
- No section-capture output = the anatomy is NOT measured; the
  receipt says so (never a silent zero).

## The cost

One window (~25 min: the restart + the four probe legs). Production
untouched.
