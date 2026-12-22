# The port queue — recipes staged, dispositions recorded

Working notes for the fork-tail and upstream port work. Full recipes from the
round-139 cont. 7 subagent scan (2026-11-08); line numbers reference our tree
at `f202781d3` (the v124-rebase head — TWO rebases stale now: the recipes'
line numbers are historical anchors, the dispositions are the live content;
the tree is v1.3.4 `12ebd414` since the round-159 promotion). **The
dispositions come from
docs/ECOSYSTEM.md's scan** — port order reflects value and risk, not just
readiness.

## The order (the scan's verdict)

1. **The v1.2.5 bump — DONE (round 139 cont. 11-12)**: 15 of 17 patches applied
   verbatim, 003-fp8-pages re-anchored onto the registry_joins move; the tree
   verified byte-identical; the v125val battery qualified it (the greedy sha
   IDENTICAL across the engine bump, hardmode 95, the vision 4/4, the walls
   83/83 s). The pin has since ridden every release-watch bump to
   **v1.3.4 (12ebd414) — the round-159 promotion** (the v134val battery,
   campaign-20261122-232612; the store re-anchored, the witness identical
   across all ten bumps).
2. **0104 warm-turns** — PORTED, MEASURED, **PARKED** (round 139 cont. 14-15):
   the mechanism engages on our KV_SHARE mode (the share-store substrate fix;
   3 done / 3 stepped aside per ON arm) but buys NOTHING — the deepened
   instrument (~9-10K loop, the fork's own shape) read off2 6194 vs on2 6292 ms.
   Explanation: our share store's per-turn radix keeps already carry what the
   warm pass adds; the fork's win existed on their snap-store base. 019 stays
   staged, NOT in the PATCHES default. The battery hardening (the
   witnessed-state gate, the four-arm drift control) is the A/B pattern now.

3. **0108 CACHE_FIRST — RETIRED FROM THE DEFAULT (the round-150 drop020val
   battery qualified the drop)**: `020-cachefirst.patch` was the
   twenty-first patch, then measured out — its live hunks were gated off at
   our bare serve (the env never reached the container; the fund-report
   hunks need an asked --prompt-cache-gib), so the +6.1% c4 attribution
   belonged to 022-shared-budgets (mainlined upstream at v1.2.7). The file
   stays on disk in the store; the record: patches/README.md's 020 entry.
4. **0110 KV_SHARD** — SCOPED, NOT PORTED (round 139 cont. 17): the fork's
   biggest single patch — 5,309 lines across ~44 files (NEW modules:
   `cuda_kv_shard.zig`/`_attn.zig`/`_keep.zig`, `kv_parts.zig`, `kv-shard-check`
   + their tests; the pool/pages/state/forward/disk machinery). The dry run
   against our v1.2.5+21-patch tree: 23 files reject with 79 hunks needing
   hands (the fork's base is `f350cd3e + 0001-0109`, much older than ours).
   The design note (inside the patch) is exceptional — the sharded layout
   (3,542 B/token a rank vs 6,380), the owner-computed attention over NCCL,
   the trash-page latent table, the part-ownership rules. THE VALUE: the pool
   holds ~1.8× the tokens — the 512K plan's own front. THE COST: a
   multi-sitting port with the §2 battery guarding it. The decision (the
   fork's measured −1.6/−3.6% decode vs 1.8× pool) is the user's when the
   512K ladder resumes; the port itself is the next major sitting's main
   work, on a fresh sitting with the recipes pattern (the warmturnsqual
   A/B pattern applies: TF_GLM_KV_SHARD=1 vs unset).

   **The digest's planning facts (cont. 19, the design-note read complete;
   tranche 1 COMMITTED on the port tree)**:
   - **No new CUDA kernels anywhere** — the whole port is host-side Zig +
     NCCL send/recv call sites; the fork explicitly did NOT port the old
     engine's `glm_shard.cu`. No sm_121 compile risk from device code.
   - **No 0109 dependency** — the disk-image/keep machinery is modified in
     place but every path is shard-conditional; unsharded disk format 1 is
     byte-identical; our native #1411 learned-states take the integration
     point's place.
   - **Fully switch-gated, byte-identical off** — `TF_GLM_KV_SHARD=1` plus
     CARRY/TWINS/CHECK knobs; the off path is proven unchanged by the
     patch's own recorded-launch test suite (150 random windows + mutants,
     all new files).
   - **The GPU check program is the port's primary validator**:
     `tf-cuda-test glm-kv-shard-check` serves a sharded stream against an
     unsharded twin IN THE SAME ENGINE PAIR byte-for-byte over seven paths
     (twins both parts, owner-computed prompts at 2,049 and 9,000 tokens,
     resumes at home / off-home with the carry, kept-in-part-1, the disk
     image) and FAILS if any path never engaged — the port qualifies on
     this plus our §2 battery.
   - **The collision map** (where our stack already touched the same ground):
     `cuda_dsa_block.zig` is the most delicate — our 005-pagerows-fix and
     006-selist-fix sit on the SAME `latent.Table` lines 0110 reworks
     (`latPt/latPs/latTable`); `cuda_state.zig`/`cuda_pages.zig` (003's
     page-byte layout), `cuda_snapshots.zig`+layout (003's fp8 parts),
     `cuda_engine.zig` (our Forward-literal fields) follow.
   - **The fingerprint struct will NOT merge mechanically** — theirs is
     layout 14→15; ours is already at 20 from our own patches. Our port
     bumps 20→21 adding `kv_shard` + `kv_shard_check` after `numerics`
     (the anchor position is identical in both trees; verified).
   - **The measurements**: the 1.8× is exact arithmetic (6,380 → 3,542
     B/token, asserted in a host unit test — safe to bank); the decode cost
     (−1.4/−3.7%) is an OLD-ENGINE measurement at single-row streams — the
     DFlash2 verify-width cost and the sharded-vs-unsharded acceptance
     identity on THIS engine are explicitly unmeasured GPU-only questions.
     Our own battery must measure them.
   - **The env plumbing**: no scripts/config.sh hunks in the fork's patch —
     the knobs are read from the environment per rank (`TF_GLM_KV_SHARD`,
     CARRY, TWINS, CHECK). Our port adds the export through config.sh's
     env-forwarded path (the export rule; the env-args gotcha applies).

   **Tranche 2 LANDED (round 139 cont. 20; all 79 rejects + 2 lost-clean
   hunks anchored, the port tree at `/tmp/v125-rebase/tf` WIP f83bd57..
   2n)**:
   - **The fingerprint** is OUR layout 21 (ours was already 20; the fork's
     14→15) — the two new words after `numerics`; the test adapted into our
     separate `cuda_ranks_test.zig` (the fork's was inline).
   - **The collision map confirmed**: `cuda_dsa_block.zig` anchored with our
     005/006 `page_rows` rule carried INTO the new `latTable` helper; our
     `tables()` plural + `pk` host-key fields preserved.
   - **Deliberate skips** (our tree integrates these grounds differently):
     the fork's `cuda_disk_image`/`cuda_disk_ranks`/`cuda_glm_disk` + their
     tests (~250 lines — our kept-states flow has no disk-image counterpart;
     `blankAs`/`seal` do not exist here), the fork's shared-segs batching in
     `cuda_shared.zig` (`segsKind`/`shared_writes`/`writeSegLatent`/
     `writeSegsLatent` — our `.mla` is the per-segment shape), and the
     `pageable()` gate (our engine never unsets pages once on; the
     `KvShardNeedsPages` refusal anchors before `ownSequence` instead).
   - **Adaptations on our own features**: our `adopted`/`openWith` prompt-
     cache flow preserved in `pagesFor`; our `heldPages`/`shared` snapshot
     params preserved; our `Snap` one-line struct; our `Kind` lacks `disk`
     (the keeps integrate differently); `copyOut` composed for our single-
     arena Pool (the fork's had a dev/host split).
   - **The fidelity check discipline worked**: 3,853 fork `+` lines checked
     against the tree; every miss classified (landed / adapted / skipped);
     it caught TWO lost-clean hunks the apply had silently dropped (the
     `Switches.read` in cuda_ranks, the `KvParts` in engine_status) plus the
     lane-host trio and the own-sequence sharded sizing — all fixed.
   - **The suite is green** (test-tool-parse-host RC=0 on the pre-fix tree);
     the REAL compile gate is `zig build compile-cuda-tests` (the fork's
     `glm_kv_shard_check` runner compiles inside tf-cuda-test) — in flight.
   - **COMPILE-CLEAN (cont. 21)**: `zig build compile-cuda-tests` RC=0 —
     the fork's `glm_kv_shard_check` runner compiles inside tf-cuda-test
     against the ported modules — AND the host suite still RC=0. Seven
     error rounds fixed: the engine_status field ordering, the idempotent-
     rerun duplicate export, the re-added host_tier import (dropped — no
     such file here), the mtp_drafts adaptation (`o.mtp and !o.drafter`),
     the fork `f.ce` lines (two sites; our Forward has no CE field), the
     pagedBytesFor arity (our head-less stateSizes), `Plan.max_parts`
     (ours at +2), `latent.max_segs` defined on our module (the fork
     0075's value 16 — our per-segment .mla never needed it), and the
     lanes pagesFor routing (the adopted prompt-cache pages are a pool
     lease via openWith; the shard home only on the openFor path — the two
     flows never compose).
   - **COMPILE-CLEAN END TO END (cont. 22)**: `compile-cuda-tests` RC=0
     WITH the check's dispatch landed (the fork's `shardCheck` wired into
     main.zig's run table — the usage-text-only registration would have
     died at runtime) and the check's body type-checked (the lazy-analysis
     blind spot closed). Seven more rounds of check-only fixes landed:
     keepAt/kept_id, the Options mtp adaptation, the e.link vestige, the
     snapshots arity, the prefill call mapping (the fork's ids,null,null,
     marks maps onto our ids,from,cancel,marks exactly), three beginOn
     calls gaining our kept arg. The disk cases stripped (our tree has no
     disk-image machinery) — the seven non-disk paths are the gate.
   - **THE STRATEGIC QUESTION RESOLVED (the user, round 139)**: "Finish the
     fork port now for a single iteration" — the watch is superseded;
     upstream #1431/#2415 remains background context only. The GPU gate
     (`kshardcheck`) is the iteration's goal, then the `kshardqual` battery
     on a PASS.
   - **THE GPU GATE ON THE REAL PAIR (cont. 25)**: two instrument failures
     fixed (the relative `-v` named-volume trap; the id-file poller race +
     the set-e kill — the handoff is synchronous now, the RC captures
     `|| RC=$?`). Window 3 failed the PLACEMENT check — the begin-step wire
     contract was mapped swapped (the fork keeps `h.a` = kept and
     re-purposes `h.depth` = the TWIN count on a begin; fixed, tranche 2zh).
     Window 4 RAN THE REAL ENGINE PATH: checkpoint digests verified on both
     ranks, weights loaded direct, steps crossed the wire, placement
     passed — then BOTH ranks faulted inside the first prefill of the
     sharded stream: `CUDA_ERROR_ILLEGAL_ADDRESS (700); kernel ?, grid
     92x1x1, block 256x1x1` (the sticky fault poisoned the context, so
     cuFuncGetName answered `?`). The launch-ring instrument landed
     (tranche 2zi, 89faa5d): every launch records its name+shape BEFORE
     launching, and a fault dumps the ring — the next window names the
     victim and the predecessors the culprit hides among.
   - **THE EXACT CULPRIT PINNED (cont. 27)**: window 6 ran TF_LAUNCH_SYNC
     (sync after every launch): `TF_LAUNCH_SYNC: launch #2893 faulted IN
     EXECUTION` — the kernel at 30x256 is `plan_scatter` (the MoE plan
     scatter, cuda/grouped.zig), and every one of the ~2,892 launches
     before it synced clean. The 0110 patch never touches the MoE files —
     the scatter reads memory the shard path corrupted (or garbage picks
     from a clobbered router scratch), so the corruption happened EARLIER
     (the last DSA layer writes at layer 43 of 45; the fault at the MoE
     plan of the same layer's block). KSHARD_SAN=1 landed: rank 0 under
     compute-sanitizer memcheck — the report names the faulting ADDRESS
     and the nearest allocation, settling whose buffer the walk-off
     touched.
   - **THE SANITIZER REPORT (cont. 29)**: `Invalid __global__ write of
     size 4 at tf_experts::plan_scatter+0x1c0 — 2,530,871,136 bytes BEFORE
     the nearest allocation` (a 512-MiB buffer). The scatter's bucket
     positions come from plan_rank's rank[] — built from the PICKS.
     Out-of-range picks (garbage router scores) never land in hist[]; the
     scatter reads uninitialized rank[] and computes a wild base (~2.5 GB
     off). The corruption is UPSTREAM of the scatter: garbage expert ids
     from garbage router scores, or a clobbered picks buffer. Suspects, in
     order: NaN latents from a misrouted latent page (the trash page read)
     feeding the router matmul; a clobbered picks buffer; a clobbered plan
     scratch. The ltable slot chain and the pool's keys/lat sizes verified
     consistent against the fork. TF_SHARD_DEBUG landed (tranche 2zk,
     6e2bf75): the picks + an x sample read BEFORE the experts consume
     them, per call — out-of-range picks prove upstream garbage; clean
     picks prove a clobbered scratch.
   - **THE PICKS ARE GARBAGE FROM CALL #0 (cont. 30)**: window 9's
     instrument: bad picks ~1,850-1,930 of 4,096 from the VERY FIRST call,
     x CLEAN (0 NaN/1,024) — the block input is fine, and the garbage
     values repeat EXACTLY across calls (720442064, -2147354444, 58417 =
     0xE431, two E4M3 code bytes): constant CONTENT in the picks' memory —
     a buffer-aliasing/layout defect (another buffer's data sitting in
     pick's memory), NOT a runtime race and NOT NaN propagation from the
     latents. The suspect: the fork's shared-buffer split (twin buffers)
     changed the scratch layout and one side of the change is missing in
     the port. The deepened dump (per-slot stride, raw picks, mlog
     scores) landed (tranche 2zl, d478292) for window 10.
   - **THE STRIDE DUMP (cont. 31)**: window 10: pick[0..23] ALL VALID, the
     mlog scores SANE at both sample points (row 0, last row), the bad
     picks spread UNIFORMLY across the 9 slots (~202-238 each) — the
     signature of whole ROWS going bad (~46%), growing slowly call over
     call. The garbage sits in the MIDDLE rows. The mlog full NaN scan
     landed (tranche 2zm, 2eba8c0): the count/range of NaN score rows —
     NaN rows make all 9 picks garbage, matching the uniform counts, and
     point at the router's INPUT (normed x rows) going NaN for exactly
     those rows (the trash-page rows?).
   - **THE MLOG SCAN BURNED ON ITS OWN BUFFER (cont. 32)**: window 11 —
     the scan buffer held 19 KB ([64 * 300]u8) while the copy needs ~74 KB
     (64 rows x 288 experts x 4 B): both ranks dumped core INSIDE the
     instrument after the mlog print (the four printed lines still
     confirmed the window-10 pattern on both ranks: bad ~1,840-1,867,
     per-slot uniform, pick[0..23] valid, mlog row0/lastrow sane). The
     buffer sized in BYTES (76,800; b02fd54); window 12 reruns.
   - **ZERO NaN IN THE SCORES — ROW 48 IS THE FIRST BAD ROW (cont. 33)**:
     window 12: mlog NaN rows 0/2048 on every call — the router scores are
     clean everywhere; the first bad pick ROW is 48 (rows 0..47 valid),
     bad slots 2-5 (float bit-patterns, the same values every call).
     The earlier x sample only covered rows 0-15 — rows 48+ were never
     sampled, and E4M3-pattern bytes are huge-but-finite as bf16
     (invisible to NaN scans). The bad-row dump landed (tranche 2zn,
     52ad9cd): x rows 44..52 + mlog rows 44..52 raw, with an
     E4-high-byte count — clean x there convicts the select/picks buffer;
     E4-pattern x convicts the sharded latents' pages.
   - **X AND MLOG CLEAN AT THE BAD ROWS (cont. 34)**: window 13: x rows
     44..52 CLEAN (0 E4-words), mlog rows 44..52 CLEAN (max score 2.81)
     — the router's input AND output are fine exactly where the bad picks
     come from. The first bad row MOVED between runs (48 -> 51) and the
     four garbage words SHIFTED ONE SLOT — an uninitialized region whose
     boundary slides.
   - **WTS IS PERFECT — THE SELECT'S PICK WRITE IS THE FAULT SITE
     (cont. 35)**: window 14's pre/post discriminator: wts rows 44/51
     carry perfect sigmoid values every call (the select's other output
     is correct); PRE-select pick rows are all-zero on call #0 and hold
     the PREVIOUS layer's VALID ids on call #1 (the buffer is reused
     across layers and the select CAN write valid rows); the first bad
     row DRIFTED again (48 -> 51 -> 59) with the same four garbage words.
     The boundary dump (pick rows 0..70 raw + a zero/valid/garbage census
     + the first bad row's neighbors + x3.picks' head — the next buffer,
     a size overlap bleeding backward) landed (tranche 2zp, 354ce54).
   - **THE BOUNDARY ESCAPED THE WINDOW — THE FULL CENSUS (cont. 36)**:
     window 15: pick rows 0..71 ALL VALID (zeros 1, valid 638, garbage 0)
     — the first-bad-row drifted past 71 (48 -> 51 -> 59 -> >71 across
     four runs; run-to-run timing, constant garbage content). The full
     census landed (tranche 2zq, 5bf9bc4): all 2,048 pick rows classified
     in one 73 KB read — bad-row count, the even/odd parity split (a
     stride-2 row-pair bug shows as even != odd), the first bad row's
     neighborhood raw. x3.picks holding the previous call's picks is
     EXPECTED (the compact copy runs during the experts' pass).
   - **THE CENSUS PARADOX RESOLVED — THE READS RACED THE STREAM
     (cont. 37)**: window 16: the FULL census over ALL 18,432 entries
     says ZERO bad rows, while the earlier small read of the same memory
     said ~1,800 bad with the first bad row drifting (48 -> 51 -> 59 ->
     60 -> >71 across five runs). Root cause: MY OWN INSTRUMENT — every
     diagnostic DtoH ran on the NULL stream (non-blocking vs the
     engine's stream): the reads raced the select's in-flight writes,
     and the drifting boundary was the select's WRITE PROGRESS at read
     time. The FINAL state is clean — the select writes valid picks
     everywhere — so garbage picks CANNOT feed plan_scatter. The suspect
     moves to the fused path's plan scratch (plan.rank/hist/items) or
     the compact copy. All 12 diagnostic reads now synchronize the
     stream first (tranche 2zr, 56d3109); the plan scratch (rank/counts)
     is dumped after the sync.
   - **THE RACE PROVEN; THE PLAN SCRATCH INCONSISTENT (cont. 38)**:
     window 17 (the synced reads): the census reads ZERO bad rows on every
     call with the sync in — the select is INNOCENT. But plan.rank is
     almost all ZEROS with three tiny entries (1, 2, 1) where cumulative
     sums belong, while plan.counts[0..1] = 401, 286 carry real values —
     the plan's own state doesn't cohere. The fault landed AFTER calls
     #0/#1 logged clean — the failing ffn call is a LATER one. The
     unverified link: the fused path's COMPACT picks (sc.x3.picks, a
     per-chunk copy the compact makes) — the plan kernels read the
     compact, not s.pick. The every-call census landed (tranche 2zs,
     b8004df): the final picks classified on EVERY ffn call, each line
     annotated with the launch ring's seq; the detail dump fires on the
     FIRST bad call.
   - **ALL 42 FIRST-CHUNK CALLS CLEAN (cont. 39)**: window 18 (the
     every-call census): every ffn call of the first chunk read clean
     final picks; call #42 — the SECOND chunk's first MoE layer
     (rows=952, the short tail piece) — logged its census at launch
     #2890 with bad 0/952, and the fault fired at #2893 INSIDE that
     call's plan chain (rank #2891 and offsets #2892 synced clean;
     plan_scatter #2893 faulted). The select is fully innocent; the
     plan buffers were trashed between calls. The prime suspect: the
     port's pool write path (tf_glm_pool_keys) at the second chunk's
     page boundary — pages the first chunk never touched. The hist/rank
     FULL scan every call landed (tranche 2zt, 7342b40) to bracket the
     trashing kernel exactly.
   - **THE BRACKET NARROWS TO THREE OPS (cont. 40)**: window 19: the plan
     buffers CLEAN at every census point including call #42 (hist bad 0,
     rank bad 0/7616), the fault STILL at #2893 inside call #42's plan
     chain. The trash happens between #2890 and #2893: only plan_rank,
     plan_offsets, and the COMPACT COPY run there — and the rank/offsets
     OUTPUT state was never read back before scatter consumed it (a
     clean launch says nothing about what they wrote), while the compact
     picks (the ids route reads) were never validated at all. The
     PRE-SCATTER bracket landed (tranche 2zu, 26176fb): the compact
     picks dumped + range-checked before route; rank/hist read AFTER
     offsets BEFORE scatter.
   - **EVERY INPUT CLEAN — THE MEMBERS BASE IS THE SUSPECT (cont. 41)**:
     window 20: the compact picks VALID (0 bad/80), rank and hist
     COHERENT (hist a valid prefix-sum), the fault STILL at #2893 — and
     the sanitizer's failing thread was p=64, whose index is provably
     small. A valid index producing an address 2.5 GB below the nearest
     allocation convicts the MEMBERS BASE POINTER itself. The PLAN PTR
     dump landed (tranche 2zv, 5d2f036): the pointers and their diffs
     against the sizes chain (items-members = P*4, rank-counts = 8,
     hist-rank = P*4) — any mismatch convicts the arena slot mapping in
     cuda_state.zig (the port's one hand-edited link).
   - **EVERY POINTER CONSISTENT TOO (cont. 42)**: window 21: the PLAN PTR
     dump — items-members 73,728 (>= P*4=65,536), rank-counts 256,
     hist-rank P*4 exactly: the arena slot mapping in cuda_state.zig is
     CORRECT. The fault STILL at #2893 — five windows of clean
     measurable inputs. The FULL host-side index validation landed
     (tranche 2zw, fff5d82): read picks/rank/hist COMPLETELY, compute
     hist[picks[p]] + rank[p] for EVERY pair on the host, report the MAX
     vs members' words — proving (or breaking) the whole index range at
     once, plus the failing thread p=64's exact triple.
   - **X IS NAN FOR THE WHOLE CHUNK-2 PASS (cont. 43)**: window 22: call
     #42's full picture — mlog ALL 952 rows NaN, wts all zeros, picks all
     zero/288, rank holding float-bit garbage (~1.028e9), the index
     check oob 2048 with max idx 1,028,079,817 — while CHUNKS 1's 42
     calls PASSED COMPLETELY (max idx 16383, oob 0). The plan chain is
     INNOCENT — it faithfully consumed a NaN x. The corruption enters
     through the mixer's x for the second chunk; the suspects are the
     shard path's own writes at the chunk boundary: the twin give-back
     (giveTwin before the first decode round) and the pool's page writes
     (pool_keys, in the ring between the calls). The every-call x NaN
     census landed (tranche 2zx, b2a3c83) to bracket the trashing kernel
     to one inter-call window.
   - **THE BRACKET IS ONE INTER-CALL WINDOW WIDE (cont. 44)**: window 23:
     x NaN rows 0/2048 at call #41 (launch #2718), x NaN rows 952/952
     (first 0) at call #42 (launch #2890) — the trash entered between the
     last ffn of chunk 1 and the first ffn of chunk 2, a ~172-launch
     window containing the hc chain's commit, the DSA/KDA writes,
     pool_keys, and — sharded — the pool's index_write/pool_keys writes
     into the pool's keys pages. The ffn's x derives from the hc chain
     whose input is b.hidden: the HIDDEN dump landed (tranche 2zy,
     a55a7a0) — NaN hidden convicts the gate/commit path before layer 0;
     clean hidden with NaN x convicts the layer-0 KDA/DSA state path.
   - **HIDDEN CLEAN, X NAN — INSIDE THE LAYER LOOP (cont. 45)**: window
     24: b.hidden is CLEAN at call #42 (0/2048) while x (normed) is NaN
     952/952 — the gate/commit path is INNOCENT; the corruption enters
     INSIDE layer 0's chain. The ffn's x comes from the SECOND hcPre
     whose input b.x the FIRST hcPost wrote (post[s]*branch + sum
     comb*x[t]). The NaN-site dumps landed (tranche 2zz): NORMED-PRE
     right after hcPre (NaN there convicts hcPre itself) and the
     POST/COMB/GATHERED trio before hcPost (NaN there convicts the
     gather/mixer's output).
   - **THE BIRTH BRACKETED TO ONE HCPOST (cont. 47)**: window 26:
     NORMED-PIECED-PRE flips CLEAN (285 straight lines, every pre of
     chunk 1) -> ALL-NaN between call #41 (chunk 1's last ffn, x clean)
     and call #42 (chunk 2's first ffn, x all-NaN) — the flip is inside
     ONE hcPre call whose input (hidden/b.x) is clean, convicting
     hcPre's OTHER inputs: the hc weights (fn_w/base/scale) or the
     Sinkhorn state (post/comb/xs/hcpart). The trio moved into postRows
     (the pieced hcPost — the flip window's combine) for window 27:
     NaN GATHERED convicts the mixer/DSA/owner path; clean GATHERED
     with NaN X-after convicts hcPost's arithmetic or the Sinkhorn
     state.
   - **THE GATHERED NANS ARE THE OLDEST SIGNAL (cont. 48)**: window 27:
     `gathered` carries sparse NaNs (1-10 of the 2,048-word sample) from
     the VERY FIRST piece glue — 291 readings through all of chunk 1,
     then 2048/2048 at the boundary; X stayed clean through chunk 1 (the
     sparse NaN rows sat outside the first-32-rows sample). The
     mixer/DSA path produces NaN rows from layer 0, piece 0 — the
     primary suspect is the DSA attention on sharded latents (the
     trash-page reads, or the twin/latent mapping). The TWINS-OFF A/B
     landed (KSHARD_TWINS0=1 in the gate phase): TF_GLM_KV_SHARD_TWINS=0
     on rank 0 alone — NaNs vanish twins-off convicts the twin/latent
     mapping; NaNs persist convicts the owner's own latent pages.
   - **THE A/B BURNED ON A ONE-RANK RUN (cont. 49)**: window 28: the
     twins-off A/B produced 0 bytes — the check is a TWO-RANK program
     and the attempt ran rank 0 alone: rank 0 sat in ncclCommInitRank
     for the whole 2,400 s timeout. Fixed to BOTH RANKS (the id file
     already staged on both hosts, rank 1 first on the join); the
     verdict line carries rc/FAIL/GATHERED-NaN counts for both. Window
     29 is the corrected A/B.
   - **THE A/B LOST RANK 0'S OUTPUT AGAIN (cont. 50)**: window 29: the
     both-rank A/B still lost rank 0's output (0 bytes, rc=124; rank 1
     saw NcclFailed: remote exited). The mktemp+mv redirection lost the
     output in the window's context; both ranks' logs now write DIRECTLY
     into the OUT dir (the main run's own shape). Window 30 is the
     direct-write A/B.
   - **THE V1.2.6 BUMP QUALIFIED (round 140, cont. 2)**: window 32
     (campaign-20261110-162034): the same-bits greedy witness IDENTICAL
     (the 80cc3802… sha holds across the engine bump), the §2 gates ALL
     PASS, hardmode 95 — the TWENTY-SECOND consecutive — the vision 4/4,
     zero strict-TF_ refusals, the walls 84/83 s, prefill 1,523,
     steady-state decode 73.1 tok/s. **The pin HOLDS at 93a2e93 (v1.2.7, the round-141 promotion)**; the
     anchors' loading row re-dated; the chart regenerated. **The pool
     plan moved** (the #2257 trade): window_rows 8 -> 32 and the KDA
     projection into each stream cost +51 MiB/stream fixed (364 -> 415)
     and 2 of the 16 TF_KV_SHARE slots (0.4 GiB) — the release buys
     32-row decode windows (the release's own +32% one-stream code
     decode claim) with the memory. The fork port (0110) stays parked;
     the A/B plumbing is the resume order when the hunt resumes.
     **Window 31 was VOID** (the PHASES-env launch — the cont. 69 lesson
     re-learned; the launch argument IS the phase list).

   - **THE CACHEFIXQUAL A/B WAS INVALID — THE ON ARM A PLACEBO (round
     140, cont. 3)**: window 33 (campaign-20261110-173035): the phase
     staged the ON arm's env as `PROMPT_PROMPT_CACHE_GIB=4` (doubled
     name, nothing reads it) — `--prompt-cache-gib` never reached the
     engine and the OFF-vs-ON comparison (3 vs 6 of 16 slots) measured
     ROOM DRIFT on two identical cacheless serves (12.1 vs 13.0 GiB
     left; the ladder across the window's restarts is monotone in room:
     v126val 11.5/0, OFF 12.1/3, ON 13.0/6, DRAFTS=0 16.1/11 — the
     fork's issue-16 class, a fifth data point). The verdict correctly
     did not fire; nothing adopted. The OFF arm stands as a SECOND
     all-pass on the v1.2.6 engine: the greedy sha 80cc3802… identical
     both arms, the §2 gates ALL PASS (g3 PASS), hardmode 95 — the
     TWENTY-THIRD consecutive, the vision 4/4, steady-state 73.1 tok/s.
     The turn-wall probe measures RE-PREFILL, not resume (turn 2 is
     slower by construction) — g3 + the funded-slots line are the
     resume witnesses. The fixed battery re-runs as window 34 with
     PLACED-flag witnesses (the container argv; the fully-funded
     phrasing "16 kept states' slots" — cuda_kv_pool.zig:262; the
     clip report ABSENT) and the drift-immune 16/16 criterion. The
     DRAFTS=0 serve's room is recorded (model -2.84 GiB, 375 MiB/stream
     fixed, FOUR full 512K windows, 11/16 slots) beside the parked
     #2181 candidate. Second launch-staging name failure of the class
     (window 31's PHASES-env the first) — captured in
     verify-shell-config-edits.

   - **WINDOW 34 VOID — THE UNGUARDED GREP (round 140, cont. 4)**: the
     battery's new argv-witness line ends in a bare `grep` (no `|| true`)
     under the script's `set -euo pipefail`; on the OFF arm the flag is
     legitimately absent, grep exits 1, set -e killed the phase before
     the greedy probe. Two consecutive windows burned by the same
     staged block (33: the env name; 34: the grep). The drift ladder
     grew a rung: w34-OFF 13.0 GiB left / 7 of 16 slots. The discipline
     review (the user's direction) lands the stage-brief + value-gate +
     phase-lint + hit-rate-watch layer; window 35 re-runs the battery
     VALUE-FIRST (the resume-vs-compute wall delta decides, not the
     slot count).

   - **THE HUNT PARKED FOR THE V1.2.6 REBASE (cont. 51, the user)**:
     window 30 (campaign-20261110-134538): the direct-write A/B repeated
     the 0-byte shape exactly (three redirection shapes failed; the
     manual run fails fast with ncclGetUniqueId — the window context is
     the variable). The user parked the defect hunt and directed the
     v1.2.6 rebase: the drift map is applied, the val battery staged.
     The A/B plumbing is the first order when the hunt resumes.

## The test-count note (do not re-litigate)

The subagent counted 33 `test "` blocks in tool_parse_test.zig at f202781d3
and flagged the "51" gate. Reconciled: the 51 is the whole tool-parse host
suite (`zig build test-tool-parse-host`) — all server-module test files
(33 in tool_parse_test.zig + 14 in tool_stream_test.zig + tool_params +
visibility + witness). Use the suite runner's count, not one file's.

---

## Recipe A — 0105, untyped tool parameter (STAGED, watch)

Files (3): `tool_params.zig` (insert `schemaUntyped` after line 78; line 122
`orelse return untyped(a, value)`; private `fn untyped` after `decode` ~137;
doc-comment line 120; +1 test after line 403), `tool_stream.zig` (fields
`untyped`/`pending_open` after line 47; `.function` state ~252–256; `.value`
state first-non-blank gate ~288; `finishCut` flush block ~368–377), and
`tool_union_witness.zig` **applies CLEAN** (blob 0d3f57ba4 byte-identical;
six expectation flips at lines 147/152/202/218/219/220).

No missing dependencies (`tool_kinds.schemaKinds` at tool_kinds.zig:129,
`closedJson`, `finite`, `json.parseText` all exist). Risks: our
`tool_stream_test.zig:88` witness-loop test's string expectations must flip in
lockstep (not read to line level — run it and update); `emptySchema` (line 69)
means schema-less parameters whose text parses as object/array now decode —
the intent, covered by the flipped witness.

## Recipe B — 0092, JSON answer beside offered tools (STAGED, watch; port
second if ever)

Files (5): `chat.zig` Reply/Prepared + `response_channel: ResponseChannel`
enum (line ~51–52, first field), `prepare()` channel computation before line
211's return literal, `generate()` gen literal + `.tools = if
(structured_json) &.{} else input.tools` + streamer gate `gen.tools.len > 0`;
`chat_generation.zig` (OURS — the fork's Generation methods live here)
streaming-visible gate lines 124–126, `finish()` harmony branch ~253 + `and
g.response_channel != .structured_json`, Reply literal ~324;
`openai_calls.zig attach()` line 13 gate (BEFORE the native_tool_format
branch); `openai.zig stream()` line 491 rename `tools`→`has_tools` + gated
`const tools = has_tools and prepared.response_channel != .structured_json`
(lines 496/500/517 call sites); `build/server.zig` json_answer test step after
line 97 (`all.dependOn(&json_answer.step)` included, mirroring the fork);
`root.zig` import after line 57; `json_answer_test.zig` drop-in verbatim (all
compile-deps verified at f202781d3: `late.DropLate/Capture/exchange`,
`Server.init` signature, Config fields, `srv.info.structures`,
`srv.grammars`, the `Compile` fixture shape).

No missing dependencies. Risks: the finish() gate attaches to the
capability-reasoning branch only (ours has native/thinking/reasoning — attach
to the third); `gen.tools = &.{}` also disables the dsml rewrites (intent);
verify `tool_grammar.structure()` produces `structural_tag` so
`tool_choice: required` stays on the automatic channel (server.zig:325).

## Recipe C — 0107, TF_TOOL_CALL_GUARD=1 (STAGED ~85%, watch; port third —
after 0092: its context carries 0092's `response_channel` line)

Files (3): `tool_guard.zig` NEW drop-in verbatim (self-contained); 
`tool_stream.zig` TextFilter gains `hid: bool = false` after line 433
(OURS has `deferred: bool = false` line 434 — keep it; set `f.hid = true`
next to line ~480's `f.hidden = ...`), Policy gains `guard`/`drop_rejected`
+ `filtering()` (line ~508; `text`/`flush`/`content` flip from `p.single` to
`p.filtering()`; **keep `parsedContent`/`kept` gated on `single`**), new `pub
fn hideCalls(a, s)` after Policy ~line 554 before `wholeEnvelope` (557),
test-tail import ~570; `openai.zig` import line 12, plan() guard block after
lines 174–178, StreamSink.call delta branch ~449, policyDelta line 458
first line flips to `filtering()`, stream() tail ~556–572 guard tail; 
`openai_calls.zig attach()` — the biggest divergence: line 14 `if (tools.len
== 0) return null;` becomes the guard block; after line 28 `const found` the
`dropped`/`base` pair; lines 30/34 gain `or dropped` with `base`.

⚠ OPEN: the fork's stream() tail scope — in OUR tree the `kept`/`prose_sent`
chain sits inside `if (tools)` (block ~541–573) and a guard request has
`tools == false`, so the dry-run placement is dead code. **Read the fork's
working-tree `/tmp/mia-fork/zig/src/server/openai.zig` stream() tail directly
and mirror its scope before porting.** Everything else is scope-unambiguous.

Tests: +4 in tool_guard.zig (`usedTools`, Policy.guard whole+streamed,
hideCalls); `test-tool-visibility-http-host` + `test-tool-parse-host` stay
green.

## Round 142 cont. (2026-11-15) — the incident: v1.2.9 broken, the revert to v1.2.7

- [x] **The v1.2.9 engine is BROKEN on this config — the pin REVERTED to
  v1.2.7 (93a2e93)**: every boot died at `cuLaunchKernel:
  CUDA_ERROR_INVALID_VALUE (1); kernel tf_exl3_prompt_down, grid
  16x146x1` — three battery restarts + the production restore,
  deterministic. The v129val battery VOID (no server line ever; the
  boilerplate qualify line fired on empty instruments). The suspect: the
  state-machine re-anchoring's empty-body markers (the kernel's body
  riding the wrong owner patch) — the next sitting's staged question.
- [x] **Production RESTORED on the v1.2.7 image** (the prod repo's own
  prepare + start.sh; the EXL3 recipe serves; opencode back). The user's
  vLLM fallback (vllm_node, FP4) stopped on both hosts after the verify.
- [x] **The crash-net RE-ARMED** — the crontab line commented for the
  round-141 maintenance window was never re-enabled; that disarm is why
  the incident persisted. Re-arm verified; the cron line's state joins
  the sitting-start checklist.
- [ ] **Queued**: the v1.2.9 kernel-defect diagnosis battery (stage
  brief first); the battery verdict's dead-measurement guard; the
  restore-rc propagation fix; the fingerprint check binding the image's
  TF_COMMIT.

## Round 143 (2026-11-16) — the v1.2.9 ABI repaired; the bump re-staged

- [x] **The v1.2.9 tf_exl3_prompt_down launch defect ROOT-CAUSED and
  FIXED**: the round-142 store's 002 carried the fork-yrow ABI's prose
  but dropped its code (the down kernel 12 params vs the launch's 11
  args, no skip_id, Scratch.yrow gone). The repair: the fused ABI
  (skip_id, i(sc.slots), i(sc.yrow)) + Scratch.yrow: usize = 0. PROVEN:
  upstream 6b9de6951 + the repaired store = the fixed tree byte-identical;
  the image rebuilt (tensorfold-native 1.2.9, the 18-patch marker).
- [x] **The Mia fork inventory landed** (docs/ECOSYSTEM.md): 121 fork
  patches classified three ways against upstream + our stack; the
  direction has reversed (Ash mains, Mia backports); the v1.2.8/9
  mainlines make 002's 0007-half and 020's overlap drop-eligible AFTER
  the bump qualifies; the residual big three: 0114 KV-shard, the PDL
  decode family, 0120 EXTRA_EOS.
- [ ] **The v129val battery re-run** (window 34, launched this sitting):
  QUALIFIED = the pin MOVES to v1.2.9-plus and the promotion sync
  follows; any FAIL = the pin holds at v1.2.7 and the defect question
  reopens with the receipt.
- [x] **Queued after the verdict — RESOLVED at the desk (round 150)**:
  the drop-verify question for 002's 0007-half closed when the
  round-148 regen adjudicated the mechanism out of the composed tree
  (native 8978c4357 supersedes it); the 020/#3125 overlap check became
  the drop020val window (the default's shrink to 17 patches).

## Round 144 (2026-11-16) — the v1.2.9 bump QUALIFIED

- [x] **The v129val battery PASSED on every instrument** (window 34,
  campaign-20261116-001527): the same-bits greedy witness IDENTICAL (the
  80cc3802… sha holds across the bump), the §2 gates ALL PASS, hardmode
  95, the vision 4/4, the walls 83/83 s, prefill 1,528, steady-state
  decode 73.1 tok/s. **The pin MOVES to v1.2.9 (6b9de6951) + the
  repaired store.** The one boot "refusal" adjudicated: the --vision
  video-library note, not a settings refusal.
- [x] **The pool plan moved in our favor** (the #3125/#2852-era
  arithmetic): FOUR full 512K windows funded (v1.2.7: three), 11 of the
  16 kept-states slots. The anchors re-dated; the chart regenerated.
- [x] **The promotion sync DONE**: the production repo took the v1.2.9
  store (a9edf9b) and its serve restarted on it — both ranks Up, the
  binary reads tensorfold-native 1.2.9, the greedy probe answers (wall
  3.1 s). Production IS the v1.2.9 engine now.
- [x] **The drop-verify items resolved at the desk (round 150)**: 002's
  0007-half was ALREADY adjudicated out of the composed tree by the
  round-148 regen (native `8978c4357` mainlines the in-place slot-write
  prompt mechanism at v1.2.8+, beyond our 2,048-row calls — the patch's
  prose predates the regen; its hunks are correct); the 020/#3125
  overlap check resolved as DROP-GATED: 020's live hunks are gated off
  at our bare serve (the TF_PROMPT_CACHE_FIRST env never reached the
  container through env_args()'s prefixes; the fund-report hunks need
  an asked --prompt-cache-gib) — the drop020val window gates the
  default's shrink to 17 patches (the round-150 stage brief).

## Round 145 cont. (2026-11-18) — the Mia 1104 re-inventory (the user's ask, the wait-window work): the patch tree holds nothing new; the PR stack and issues carry six items — desk-checked against our v1.2.9 tree the same sitting

**The renumbering (their 2026-11-11 change)**: their former 0107–0117 are now
**0111–0121** (the four TP=4 patches took 0107–0110). Every crosswalk in our
docs citing their old numbers needs the translation; their next PR merge
renumbers again (the open stack runs to 0140).

**The patch tree (121 engine patches on TF 1.1.9 @ f350cd3e)**: nothing
genuinely new — everything maps to our adopted/assessed/queued/parked set.
Their genuinely new work is the UNMERGED PR stack (0122–0140) and the issues.

**The six items, with the desk-checks run against our v1.2.9 tree
(6b9de6951) the same sitting**:

1. **The `--vision-video-tokens` reservation (their issue #34) — the one
   CONFIG candidate; the desk-check CONFIRMS it applies to us.**
   The v1.2.9 source: `cli.zig` defaults `vision_video_tokens: u32 = 16384`;
   `cuda_images.zig` rowLimit() reserves `image_tokens + video_tokens` rows
   whenever the checkpoint carries video ids (theirs does), and
   `streamBytes()` (= rowLimit × out_hidden 4096 × 2 B) feeds the pool plan
   via `extra` (cuda_native.zig:373-374). **Our own boot line carries the
   cost: 415 MiB fixed each — of which 16384×4096×2 = 128 MiB/stream is the
   video reservation (with image 2048's 16 MiB, 144 MiB of the 415)**, and
   `--vision-video-tokens 64` frees ~127 MiB/stream ≈ **0.5 GiB/rank at c4**
   into the fp8 paged pool. No output byte moves (video is never served on
   our line; `libtfvideo.so` absent — the boot line says so). **Value
   question for the brief**: does the freed room admit more pages / a
   5th stream at the 524,288 window, or a larger TF_KV_SHARE kept-states
   set, measured by the pool-pages line + the §2 battery as guard? Cheapest
   arm: flip the flag in config.sh's serve_args, one window alongside an
   existing battery. NOTE: their issue flags "planning no video rows at all
   would be an engine change, for upstream" — the flag is the config-only
   path; the engine change is a line for docs/ECOSYSTEM.md, not a patch.
2. **L2PF — RE-LABELED from port candidate to config A/B; expected value
   ~zero on our shape.** The desk-check: `TF_GLM_L2PF` exists natively in
   our v1.2.9 tree (cuda_l2pf.zig; "on unless 0" for the knobs, `named`
   false by default) AND our production boot log already prints the L2PF
   line ("134 rows, 932 MiB a decode window, 2 CTAs a site, 150 GB/s") —
   **it is already active at GB10 defaults on our serve**. Their measured
   value: +2% one-stream, flat at 4/8 streams; our production is 4 streams
   at the 524,288 window. Nothing to port, nothing to flip; the round-141
   "port candidate" note is resolved by the fingerprint mainline.
3. **`TF_DSV41_PREFILL_SHARE` (their PREFILL_SHARE=0.68) — the env exists
   in our tree but is DSV41-scoped** (environment.zig: `.scope = .dsv41`),
   not GLM — the mixed-traffic knob their chat-beside-prefill receipt uses
   does NOT exist on our line. Watch: if mixed-traffic value ever justifies
   it, it is an upstream-request line, not a port. (Their receipt: a chat
   beside a long prefill keeps 12.9 tok/s, first token ~47% later.)
4. **The KV-shard brief's hazard list (their PR #42–45 defect receipts)**:
   the seating defect (a cold pass seated away from its held prefix → every
   keep refused, 207 s re-prefills), the recall-home defect (a state's home
   ≠ its pages' part → a 7-hour hang), their guard counters
   (`kv_shard_keeps_refused_total` / `kv_shard_carries_total`) and the
   `TF_GLM_DISK_FAULT=n` drill as the fault instrument; their pool
   datapoint: 8,704 pages (4.46M tokens) with share+shard at reserve 5 —
   the number our brief can aim at. Feeds the queued 0114 brief; no new
   window.
5. **`StagingFull` long-state skips (their #49) — CHECKED, CLEAN on our
   side**: zero `StagingFull` lines in production's logs and no receipt
   hits; our native #1411 tier does not carry their staging-permit defect.
   No action.
6. **The #1779 caution recorded**: upstream itself turned OFF the shared
   draft reservation for DFlash2 (`cc2fa8d23`/their #2720) because a cut
   chance left a stream at zero drafts while its peers decoded — never
   adopt shared draft reservations for DFlash2 from upstream main.

**Also noted**: their block-FP8 cells decode 31–52% slower than EXL3 at
equal prefill — independent confirmation the EXL3-only line is the fast
line; their community complaints run against their OWN old Python recipe,
not against our native-vs-native discipline; their repo health is active
but their engine base (1.1.9) is ~1,059 commits behind our v1.2.9 pin.

**Posture (UPDATED round 152: the round-147/148 actionable RESOLVED)**:
the vision-video-rows flag ran as the videorows window
(campaign-20261118-102606) and ADOPTED — VISION_VIDEO_TOKENS defaults
to 64 in config.sh (the freed 152 pages ≈ 0.75 GiB/rank of pool,
the witness identical, hardmode 95 the thirty-sixth consecutive);
production carries it since the round-151 promotion. The queue has no
open config-side item. The remaining candidates are upstream-gated or
user-parked (the round-152 desk triage in the entry above).

## Round 152 (2026-11-19) — the discounted-knob sweep: the desk triage (no windows burned)

The (user) directive: re-measure the discounted/dismissed knobs with the
highest reported increases, quality uncompromised — with a
divide-and-conquer methodology to minimize test runs. The desk pass ran
first; its adjudications stand on the code and the receipts:

1. **#2856 batched shared MTP — DEAD ON OUR LINE (the desk proof)**: the
   highest reported number on the record (+19.3/+19.6% four-stream chat),
   but the mechanism does not reach our serve. `draftShared` is called
   only from the MTP head's chained-draft path (cuda_follow.zig:438,
   cuda_mtp_lanes.zig:84); no `dflash_*` file references
   `draft_streams`/`draftShared`; DFlash2's block pass
   (`dflash_block.pass`) is already ONE batched pass for all S streams;
   our serve passes `--drafter` (DFlash2) and never runs the MTP head's
   chains; upstream's receipts are NVFP4+MTP. A port would A/B a code
   path our serve never takes — the value gate would read flat BY
   DESIGN. The 0.5-window cost avoided. Re-opens only on an
   MTP-drafted checkpoint. (Receipt: the v1.2.10 tree, the PR head
   `b8d68bc0`, both read this sitting.)
2. **#2852 EXL3 whole-pass routing — already IN PRODUCTION**: merged
   2026-11-12 (`9247585e6`), an ancestor of the v1.2.10 tag (verified),
   carried free by the round-151 bump. The round-141 "rebase carries
   #2843 free" expectation landed WITH #2852 also aboard. Nothing to
   remeasure — the prefill front's 100.1%/1,524 row is its receipt.
3. **TF_LOAD_PREFETCH — no headroom**: `default_readers = 16 =
   max_readers` (checkpoint_prefetch.zig); our serve runs the default.
   The loading front's one behind row (83 vs 80 s) has no knob left.
4. **The never-A/B'd env knobs triaged into three classes**:
   - **Already-on upstream defaults** (inherited optimizations, not
     levers): TF_GLM_KDA_DECODE_WIDE, TF_GLM_DSEL, TF_GLM_PROMPT_PAIR,
     TF_GLM_PDL, TF_GLM_OVERLAP_PIECES.
   - **Structural/diagnostic, no perf claim**: TF_GLM_CONTEXT_CEILING,
     TF_GLM_REQUEST_STARTS (refused with KV_SHARE), TF_GLM_PROMPT_TAIL
     (rank-0 cache rule), TF_GLM_DFLASH2_LOG/PROF, TF_GLM_PROF.
   - **Live candidates** (the measured-out screen below): the
     never-A/B'd lever list the methodology's level 1 takes next.

The funnel: level 0 desk triage (free — this sitting) → level 1 the
arm-pair screen (one window, order-matched pairs, the ±5% same-window
band) → level 2 the value battery on survivors only.

## Round 206 (2026-12-22) — the v148val battery: pending on the needle leg

- [x] **The v148val battery ran on v1.4.8** (campaign-20261222-001643):
  the §2 gates ALL PASS, the witness IDENTICAL, hardmode 94 x2, the
  vision 4/4, the hostcache giant-resume CARRIED (turn-2 2 s vs 160 s).
- [ ] **The needle-grid leg never ran** — the brief's fourth safety
  leg; the phase code lacks it. The round-204-cont needle 20/20 is
  v1.4.7 evidence, not v1.4.8. VERDICT PENDING: the next window runs
  `cardbattery summary` on the v1.4.8 serve; its needle part completes
  the verdict. The pin stays at v1.4.7 until then.
- [ ] **The staging corrections owed**: the v148val phase header's
  stale v1.4.4 prose; the STAGE_BRIEF's wrong campaign cross-reference
  (the round-202-cont.52 verdict cites the v147val receipt).
