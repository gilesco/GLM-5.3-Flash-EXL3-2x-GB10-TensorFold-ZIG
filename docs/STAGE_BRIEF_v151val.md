# Stage brief: v151val — the twenty-seventh bump: v1.5.0

## The question

Does the promoted line fold v1.5.0 (`63932098`, 494 commits since
v1.4.10 — the heaviest rebase: every member's file set touched by
upstream's GLM-CUDA refactor) with the store re-anchored, and hold
every gate on the adopted serving mode (the GRAPHS default rides)?

## The value-if-yes

- The line stays current (the round-141-cont-50 policy). EIGHT
  releases in fourteen days.
- The user-visible carriers: the streaming loaders + the cold-boot
  trim (#11845/#11801/#12121 — the boot wall), the host-SIMD
  prompt-cache lookups + sparse KV probes (the decode path's host
  side), the per-stream ITL telemetry (#12165), the opt-in
  autotune governor (#10886). The GRAPHS adoption (+5.7%
  aggregate decode, round 216) rides the fold.
- The flip decision arrives with the same evidence shape as
  v150val: the witness, the §2 gates, hardmode ×2, the vision
  suite, the hostcache value.

## The fold receipt (banked before any window)

- The compose: compose-v150 + tag v1.5.0 → 5 conflict hunks in 3
  files. cuda_forward/cuda_moe: OUR machinery + the tfq6 branch
  (the fork-primary rule). tool_parse: THEIRS (#12182's
  tool_json_close/tool_closers generalizes our member's
  envelopeCloser — the same capability verified line-by-line; the
  member's keepName/argumentsClose hunks survived untouched).
- The line-level fidelity: 2,301 `+` lines across the 9 members;
  the misses are the two documented adaptations + 4 comment lines.
- The regen: every member re-cut as diff(v1.5.0 → compose-final)
  over its disjoint file set; one seam defect + one CWD defect
  caught before any false green.
- **THE ROUND-TRIP GREEN**: pristine v1.5.0 + the regen store =
  the composed tree, zero diffs.
- The desk gate: the build compiling through the regen store at
  this brief's writing; DRY_RUN follows its rc.

## The instruments

- The witness `80cc3802…` at boot — on the REGEN store + the v1.5.0
  engine. A change here is a FINDING (the heaviest rebase touched
  our CUDA kernels' host glue), not an automatic fail — the §2
  content gates (g1–g5) are the real bit-safety gate; the receipt
  records the sha either way.
- The §2 gates g1–g5, hardmode ×2 (≥ 94), the vision suite 4/4.
- The hostcache value: turn-2 resume vs the turn-1 cold.
- The adopted env rides: TF_GLM_GRAPHS=1 + TF_GLM_INDEX_SHARE=0
  (the round-216 adoption), the 6 GiB store, the clock caps.

## The kill criterion

- Any §-gate miss or hardmode < 94 = the fold does NOT qualify;
  the pin stays v1.4.10 (production untouched — the flip is the
  user's call).

## The cost

One window (~60 min: the prepare rebuild ~25 min + the battery).
