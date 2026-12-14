# Stage brief: the v1.4.3 rebase (the round-141 bump protocol, applied)

**The question**: does the promoted store re-anchor cleanly onto v1.4.3
(`d3229b7fd6`, 1,100 commits since v1.4.2) with the §2 gates, hardmode and
the needle holding — and does the giant-resume fix carry over?

**The value-if-yes**: the production line rides upstream's current release
(the support horizon widens), plus the release's real GLM content lands:
request-start snapshots with shared KV pages (#5377), the resident kept-slot
default (`TF_GLM_KEPT_SLOT` — a finished stream's state stays in its slot
until reuse), the mul1 fixed-K grouped decode tiles (#7366 — mcg-scoped
templates land beside our 012), the DSA column-sharding opt-in at TP=2,
`TF_GLM_PREFILL_TRACE`, the `tensorfold verify` CLI. The user-visible
number at risk: none of these move the anchors by themselves; the battery's
bar is "no regression" (hardmode >= 94, the witness `80cc3802…` IDENTICAL,
the needle grid intact, the §2 gates ALL PASS).

**The desk-gate (done BEFORE any window — this brief's evidence)**:
- The replay map, built on scratch worktrees: 5 of the 11 hunk-carrying
  members apply CLEAN on pristine v1.4.3 (004-packed-s2, 008-loaddirect,
  009-moeside, 013-zprompt, 023-launchsync). SIX need the re-cut:
  001-absorb-mma (engine/forward/prompts/ranks hunks — v143's ranks
  rework moved the anchors, 118 diff lines in cuda_ranks alone),
  002-exl3prompt (exl3_experts.cu + exl3_prompt.zig), 003-fp8-pages
  (the marriage: 4 files fail — glm_family_host.zig, the contract
  registry/joins, cuda_native.zig), 010-tools256 (tool_parse.zig —
  v143 added a schema normalize opt-in around the call sites),
  012-zmoe-fuse (exl3_grouped.cuh — the FIXED_K2 template param landed
  beside our hunks), 017-topk4b (cuda_exl3.zig).
- The 8 header-only members (005/006/007/011/014/015/016/018 — content
  carried by the later members per their REGEN-NOTEs) apply as no-ops;
  they need no re-cut.
- **The adopted host-cache fix survives**: TF_GLM_HOST_CACHE read by
  cuda_snapshot_pages.zig:12-14, hostCacheBytes() unchanged,
  cuda_kv_pool.zig + cuda_memory.zig UNCHANGED between v1.4.2 and
  v1.4.3. The production flip (PROMPT_CACHE_GIB=4 + TF_GLM_HOST_CACHE=1)
  migrates as-is.
- The #2843 grouped-grid fix (the round-162 headline expectation) is
  ALREADY IN v1.4.2 (shipped in v1.2.8, an ancestor — verified
  `merge-base --is-ancestor`). The release note's "possibly #2843" is
  withdrawn: we have it.
- The new diff mass in our territory: ~700 changed lines across the
  14 files the 6 conflicting members touch (the largest: cuda_ranks
  118, cuda_engine 111, cuda_forward 88, glm_family_host 82).

**The cost**: the desk-side re-cut of 6 members against ~700 lines of
drift (the conflict-by-conflict shape of the v1.4.2 rebase: 3 re-cuts
through the compile gate there — budget the same here), the composed-tree
round-trip verify (pristine v1.4.3 + the store = the composed tree, zero
diffs), the store regen git-native (headers verbatim, bodies as git
diffs, REGEN-NOTEs appended), then ONE window: the vNNNval battery (the
§2 gates + hardmode >= 94 + the needle grid + the hostcache value
re-check on the funded serve). Production untouched until qualified.

**The kill criterion**: the composed tree fails the compile gate twice
on the same member, or the battery's hardmode reads < 94, or the
needle's d50/522K column regresses — the pin stays v1.4.2 and the
window is written up as the receipt.

**Alternatives rejected**: (a) skip the release and stay on v1.4.2 —
rejected: the release carries real store-territory rework
(request-start snapshots) and the (user) decision round-141 cont. 50
says wait-then-rebase; (b) jump straight to the release's new opt-ins
(KEPT_SLOT / DSA_COLUMNS / REQUEST_STARTS) without the rebase —
rejected: they build on the new snapshot machinery, two value questions
in one window is refused.
