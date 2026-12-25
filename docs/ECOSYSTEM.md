# The ecosystem around us: what other GLM-5.3-Flash stacks do, and what it means for this repo

Researched 2026-10-23 from forum thread 381350 (read end-to-end — receipts in
docs/LAUNCH.md) plus each repo's own README. Question this page answers: **is
there anything in the community stacks that should change how we run, tune, or
build on the 1.1.x native line — without importing their complexity?**

Our standing bias, unchanged by the research: this repo's differentiator is
*easy to use, easy to get started with*. Ideas are welcome as **config knobs,
preflight checks, or doc pointers**; frameworks, patch ladders, and multi-file
config regimes are not.

## The field at a glance

| repo | engine | what it runs | headline numbers (their own or the thread's) |
|---|---|---|---|
| kindlingai/glm-5.3-flash-gx10 | vLLM + "mentat" scheduler | NVFP4, DFlash2 adaptive-k, dual-root RoCE | won kindlingai's six-config shootout; all-reduce 110→190 Gb/s, +11% prefill |
| technigmaai/glm-5.3-flash-gb10-tp2-native | vLLM native TP2 | NVFP4 FP4-Local, DFlash2 | thread's quality/speed leader: 96 max TEB, 2678 pp |
| kindlingai/glm-5.3-flash-exlr8-gx10 | vLLM + exlr8 MoE kernel | **EXL3-trellis experts** (k2/k3/k4) | decode +3–8% vs NVFP4, KV +15%, prefill −7.7% (open gap); k3 TP2: 84.2 code t/s, 4.2M KV pool |
| eugr/spark-vllm-docker | vLLM (regular + B12X images) | recipe system for many models; GLM-5.3 = B12X + MTP + 1M ctx | the hub the other vLLM stacks are derived from |
| Entrpi/glm-5.3-flash-exl3-2x-spark | vLLM | **EXL3 4-bit** checkpoint, 1.29M ctx at parity | the other "easy button"; one-shot installer with rollback |
| Alexbob0/glm53-flash-tensorfold-zig-2x-dgx-spark | TensorFold native Zig (`0ca16774`, a post-v1.3.8 main commit) | **8 engine patches + the EAQ Dense v3 line** (a calibrated EXL3 K8/K6 dense pack: 119 ungrouped projections at 8 bpw, 197 grouped at 6 bpw, BF16-parity NLL 1.50665 vs Q8's 1.50609; the patch + the HF pack + a reproducible quantizer) | HumanEval 860 samples 96.0% (BF16 parity); quality.py 0.74507 beats their own Q8 reference; the 5-needle 458.7K probe 5/5 at 1,576 tok/s cold prefill; the upstream PRs #6249/#6250/#6251 open |
| goshi/tensorfold-spark-dashboard-metrics-exporter | bridge, engine-agnostic | **TensorFold metrics → Spark Dashboard** | zero-dependency; primary profile targets our engine line |
| 0rand / DragonScale / rodman80 / gitcommit90 / kindlingai gr8 / aidenle | misc | NVFP4, W4A16, single-Spark, from-scratch CUDA | different hardware targets or quant lines — noted, not studied |
| 0rand/glm53-tensorfold-spark (`main-0rand`) | jayleaton-family fork (TF 0.3.4-era base) | **EngineMetrics/Prometheus patch 0710** (engine-native request/token/draft counters, five latency histograms, KV-pool gauges); isolated image tags; a 1.57M-token shared KV pool at lowered guards; ToolEval Q1 93/100 | first studied 2026-11-17 — see the dated watch entry below |

Community benchmarks of *our* repos from the thread (receipts in LAUNCH.md):
**G647 (production 0.6.6, fp8 dense+KV) = 93.0 max TEB / 52.7 t/s sweep / 93.9%
depth score — the best EXL3 stack measured**; bernisse runs our 1.1.2 line
unqualified for weeks at 94/100 tool-eval; giles8 confirms real concurrency
(>100 tok/s aggregate).

## What transfers to us — three tiers

### Tier 1 — adopt now (zero complexity, config/doc-level)

1. **goshi's metrics exporter is built for our engine.** Its `zig-v1` profile
   targets exactly the TensorFold native line (`tensorfold_*` underscore
   families + `/health` JSON), and `python-v1` targets production's 0.6.6
   (`tensorfold:` colon families). Zero engine changes, stdlib-only, systemd
   unit included, honest omissions (no faked KV% or queue numbers), persistent
   counters across restarts. This is a free operability win for the whole site:
   run it beside whichever stack is up, point Spark Dashboard at :8004.
   *Caveat to verify on our first trial:* the README's examples assume the
   engine on `:8002`; ours serves on `:8000` — set `TF_UPSTREAM` accordingly.
2. **Never pin `NCCL_IB_GID_INDEX`** (kindlingai's hard-won rule: RoCE GID
   tables reorder across reboots; derive at start). We already don't pin it —
   recorded here as an **invariant**, so a future tuning session doesn't
   "fix" that.
3. **CPU clock verification at preflight** (MaTeZZ's finding, now in
   `scripts/run-qualification.sh`): kernel 6.17 ran Grace at floor clock with
   `scaling_cur_freq` lying; the `acpi_cppc/feedback_ctrs` probe is the honest
   number. Our hosts run the good 7.0.0-1019 kernel — the campaign logs
   delivered MHz anyway, so a regression can't hide.
4. **Headless hosts for the heavy runs** (eugr + kindlingai both require it:
   desktop sessions cost GB10 real memory and, per kindlingai, CPU/GPU share
   one power budget). Both our hosts are SSH-driven already; noted so a future
   "why is decode low" session checks this early.

### Tier 2 — measure on our stack, hand the data to upstream (not code we write)

1. **Adaptive-k DFlash2.** kindlingai picks draft length per step from a live
   cost/acceptance model; MaTeZZ measured acceptance ~2.3 (prose) / 4.5 (code)
   / 5.8 (JSON) at temp 0 — draft depth should match the task. TensorFold's
   DFlash2 uses fixed rounds. We can't set this via config, but our
   `TF_GLM_PROF` sessions + the campaign's cliff phase produce exactly the
   acceptance data an upstream adaptive-k (or deeper rows per #1059) needs.
   Collect, don't implement.
2. **Prefill fairness.** kindlingai caps one prefill's share of each scheduler
   step (`LONG_PREFILL_TOKEN_THRESHOLD=2304`) after a 120k-token prefill
   blocked a 12-token request for 78–90s. Our engine interleaves prefill and
   decode (prompt passes) — the thread says vLLM stacks can't. Whether a deep
   prefill stalls concurrent decode *on our line* is exactly what the
   campaign's depth + cliff phases will show. If yes: that's a measured
   upstream ask with numbers attached.
3. **Spin-wait / heat.** kindlingai's `busy_loop_s=0.002` patch trades spin
   latency for ~20°C and decode loss on GB10's shared power budget. Upstream
   1.1.x already moved followers to sleeping ranks (#1053). The head's idle
   behavior between steps is unmeasured for us — a one-window `TF_GLM_PROF`
   + `clock_mhz` check closes it.
4. **Structured-output draft truncation** (MaTeZZ's mechanism for our
   concurrency cliff): one `json_schema` request disables draft truncation for
   the whole batch (31.5 → 22 tok/s per stream). The campaign's cliff phase
   tests this directly; if it reproduces on 1.1.2, it's the single most
   valuable bug report we could hand upstream (as data, not a patch).

### Tier 3 — watch, don't adopt (engine-specific or out of scope)

1. **EXLR8 (mmastrac's EXL3-trellis experts).** The one genuinely EXL3-family
   development in the field: per-layer k2/k3/k4 expert rates decoded by a
   custom MoE kernel, beating NVFP4 on decode (+3–8%) and KV (+15%) with an
   open prefill gap (−7.7%). Serving an EXLR8 checkpoint would need a loader
   in upstream TensorFold — out of our hands, but if it lands, our line gets
   smaller experts and bigger KV windows from the same trellis math we already
   serve. **Watch item #1.**
2. **Dual-root RDMA collectives** (kindlingai's arx, both CX7 PCIe roots,
   all-reduce 110→190 Gb/s). Our `NCCL_IB_HCA` (the site's cabled HCAs, set in
   `local.sh`) already names both roots and rank logs confirm 2 HCAs —
   effectively the same idea via NCCL. Nothing to change; the rank-log line
   stays in every receipt.
3. **B12X / megamoe / marlin kernels, mentat scheduler, InstantTensor
   loading** — vLLM-side engineering. Our warm digest cache loads in ~223s,
   comparable to kindlingai's ~3-minute processed-weight snapshot restarts.
4. **PMU128 prefix-cache patch** (eugr stack; 92–97% hit rates on full-prefix
   hits) — maps to upstream's existing prompt cache; revisit only if our
   cache-hit path ever shows recompute waste.
5. **RecoverSSM, dispram, 3–4-node rings, NFS weight sharing, W4A16,
   single-Spark quants** — different topologies or kernels; no path to us.

## Ease-of-use: our stance vs the field

Entrpi is the community's other "easy button" (one-shot installer with
rollback, 1.29M context at parity) — and it's vLLM-based, which means the
config regime is a `.env` with drift risk between releases; the thread
contains at least one write-up of exactly that failure (configs breaking
under them across upgrades). technigmaai fights the same problem with
discipline: a menu launcher plus `VERSIONS.md` pinning every image.

Our answer is structural, not cosmetic:

- **all knobs are guarded** in `config.sh` (one file, validated, with the
  prepared-marker check) — site identity lives in git-ignored
  `scripts/local.sh` / `docs/SITE.md`, so upgrades can't clobber it;
- **one-command qualification** (`scripts/run-qualification.sh`) with a
  production guard, phase markers, and append-only receipts — reproducibility
  is a default, not a discipline the operator must maintain;
- **every change lands with its receipt** in docs/LAUNCH.md.

That is the line we hold while borrowing: exporter → doc pointer; fairness /
adaptive-k / cliff → measured data for upstream; EXLR8 → watch. Nothing in
this research justifies adding a second config system, a patch ladder, or a
menu launcher to this repo.

## Upstream-watch list (track only — we post nothing to upstream repos)

| item | why | trigger to revisit |
|---|---|---|
| EXLR8 checkpoint loader in TensorFold | EXL3-family; smaller experts, bigger KV | upstream issue/PR appearing |
| adaptive-k or deeper DFlash2 rows (#1059) | acceptance data says depth should flex | engine release notes |
| prefill/decode fairness knobs | if our cliff phase shows deep-prefill stalls | campaign verdict |
| head idle spin behavior | GB10 shared power budget | TF_GLM_PROF window |

## Upstream PRs that bear on our fronts (rechecked 2026-11-12, round 141 cont. 45; perf-gated policy: nothing to bump to)

**The 2026-11-12 read (the subagent sweep, read-only)**: v1.2.7 is STILL the
newest tag (published 2026-11-11 17:18 UTC, target `93a2e93` — our promoted
pin is current); main moved only ~15 commits past it since our check, all
non-inference (#2750 cortheon search/registry parsing — its own changelog
line says "does not reach inference: no lane, sampler, precision or
prompt-processing change"). **#2852 (EXL3 whole-pass routing): still open,
mergeable-clean, but upstream's own device receipts remain queued** ("tf-cuda-test
glm-exl3 on a GB10 with fresh records, then a TP=2 A/B on two GB10s" — the PR
body's own words). **#2856 (batched shared MTP): still open and DIRTY**
against main; only the `glm-mtp-shared-check` device check remains before
THEY land it — and its TP=2 receipts are on the record (the 2026-11-11
07:03 comment: two GB10s, NVFP4+MTP, tokens equal 52/52 in both run
orders, four-stream chat +19.3/+19.6%, code +7.2/+7.8%). **ROUND 152
DESK ADJUDICATION: #2856 CANNOT ENGAGE ON OUR LINE — the port is DEAD
here, not deferred.** The PR batches the MTP head's chained drafts
(`draftShared` is called only from cuda_follow.zig:438 and
cuda_mtp_lanes.zig:84; no `dflash_*` file references `draft_streams`/
`draftShared`; DFlash2's block pass `dflash_block.pass` is ALREADY one
batched pass for all S streams). Our serve passes `--drafter` (DFlash2)
and never runs the MTP head's chains; upstream's own receipts are
"NVFP4 with MTP". The value gate would read flat BY DESIGN — no window
burns on it. Re-opens only if the line ever serves an MTP-drafted
checkpoint. **#2852 (EXL3 whole-pass routing) MERGED 2026-11-12
(`9247585e6`) and is an ancestor of the v1.2.10 tag (verified
`git merge-base --is-ancestor`) — it rode the round-151 bump FREE and
is already in production.** The older "still open" note is withdrawn.

The releases: v1.1.3 (2026-10-23) remains the newest and carries **no glm/cuda perf
content** (round 13's verdict stands); `main` is 136 commits ahead of our pin —
Flash Next/HIP/Windows/app heavy, **nothing glm-perf**. Staged locally instead: the
**GLM slot-leak fix** (upstream `7d330e24d`, #1218 — a released stream left its queued
draw's ring slot taken; every completed/cancelled request leaked a slot until restart;
1-line `patches/glm-slot-leak.patch`, bit-invisible) and the **router-ks2 patch**
(PERF_PLAN Front 2 Lever A2).

**The 2026-11-24 watch check (round 161)**: v1.3.4 is STILL the newest tag —
the release watch (armed at PIN_TAG=v1.3.4) correctly holds. `main` moved
**702 commits past v1.3.4** in three days (39 on the 22nd, 236 on the 23rd,
427 on the 24th — the fastest arc on record; the pre-release climb pattern
suggests a tag is being gathered). The GLM-relevant content, none of it perf-
front material for our line: **#3790's `TF_GLM_VISION_FUSED`** (the image
tower's attention on the shared full-attention kernel instead of two
cuBLASLt products around a softmax — opt-in, OFF by default, and its sums
run in another order so image replies can differ: NOT bit-safe, so the
knob's own note disqualifies the standing config's witness discipline),
**d0fbf6bd's retain-completed-shared-prefixes-on-prefill-cancellation** (a
correctness/efficiency fix on the prompt-cache path worth folding at the
next bump), **1d7cc5fe's wide-factored-decode 64-pair tile match** (opt-in),
and the **#4856 prompt-cache flush retain count** (a `retain` parameter
keeping the most recently used prompt states through a flush — engine-level
resume value on a path our #2699 closed at the API level; watch it). The
rest is MiniMax/Qwen/Flash Next/H3/OCR/app and the host KV tier (#1501) —
other families' fronts. No bump action: the pin holds at v1.3.4 until a
tag lands, and the watch fires on it.

**The 2026-11-24 community sweep (round 161, the read-only subagent scan +
the desk checks on its top claims)**: the full report's items go to the
ledger as candidates; the desk verdicts first —
- **The "sampled traffic gets no drafts" premise is FALSE on our line**:
  the community report's top decode candidate (B1 — Gumbel-coupled
  drafting, motivated by a claimed draftless gap on sampled requests)
  assumed the engine gates drafts on greedy-only serving. OUR engine
  carries keyed sampling natively (`/v1/models` capabilities reads
  `greedy_only: false`) and the draft gate keys ONLY on `--no-drafts`
  (`chat.zig:199`), not on the request's sampling — sampled requests DO
  draft on our serve. The candidate dies at the desk; no window spent.
- **The drafter-precision question stands** (B2): knapcio's FP8-drafter
  linears cut the draft graph 27% with acceptance unchanged; the
  local-inference-lab MXFP8 DFlash2 copy serves token-identical on two
  community stacks. Our drafter serves incoai's BF16 revision — what
  precision our draft path actually computes is a loader/source question
  before any window.
- **The MGEMM/MMA-operand EXL3 prefill mechanism stands as the strongest
  externally-receipted prefill lever** (exllamav3 1.4.8: ~480 →
  2,040-3,926 tok/s on the 170HX rig — 5-8×, decode unchanged): decode
  trellis tiles straight into MMA operands at prefill shapes instead of
  compute-bound dequant. A port-shape ask alongside the standing #1080
  expert-batching one.
- **KX7 exact dense weights (upstream issue #2498, hughmadden, the proof
  branch public)**: 11-bit Huffman two-class pack of the BF16 dense
  linears — replies exactly equal to BF16 (105/105), decode +11-16% solo,
  +6-24% at 2/4/8 streams, rank 0 holds 2.7 GiB less. THE
  EXACTNESS-PRESERVING BRACKET for our DENSE_BITS family — the prior that
  sizes any future dense-bits window's quality risk. Upstream-gated until
  merged; watch it into a release.
- **The single-vs-team trap (Anantus)**: at c4 speculation-on/off are
  EQUAL on their 4xGB10 rig — our serving shape sits exactly at the
  break-even; worth ONE A/A-style arm (drafts-off at c4) if a window is
  ever staged in that neighborhood, not a dedicated window.
- **Do-not-re-propose additions from the community's own negative lists**:
  W8A8 (rounds activations — theirs too), q4 dense (quality — theirs
  too), dual rails ≈ 0, 8-bit draft head no gain, re-tuned 8-bit drafter
  kernels no gain, DSpark drafter −15-20% vs DFlash2 (licensing value
  only, and DFlash2's CC BY-NC-ND terms deserve a standing note).

**The 2026-11-24 upstream sweep (round 161 cont. 1, the second read-only
subagent scan — PRs/issues/changelog verified on main `9a38b1f7b`)**:
the composition picture for the line's next window set —
- **`TF_GLM_INDEX_SPLIT=32768` is IN OUR PIN, bit-safe, and unadopted**
  (the v1.3.4 changelog's #4510; the knob sits at default 2048 in
  cuda_ranks.zig): below the split position the indexer's
  scores/pools/rows stay local per rank with NO blocking all-gathers;
  upstream's own note records 1-2% prefill at 128k. Our serving profile
  (short agent prompts under a 524k ceiling) sits entirely inside the
  local band, so the skip engages on every chunk. Zero-bump: a config
  flip + one order-matched A/B window. NOT in our closed list; no A/B
  receipt exists on our line.
- **`TF_GLM_GRAPHS=1` (#2279, open)** — the only candidate with a
  MEASURED number on our exact topology: GPU idle is 3.6-5.3% of a
  decode window at TP=2 (nsys, two GB10s); graph replay removes it →
  decode +3.3-3.6% at 1/2/4 streams, tokens equal (14/14 incl.
  drafted==undrafted). Composes with our adopted PDL: PDL chains
  dependent launches; graphs delete the host launch overhead — the nsys
  data says the residual class is real even with PDL. DFlash2 taps are
  NOT graphed (partial coverage on the drafted path). The decode
  composition candidate.
- **#4701 (open draft) — Mia's 0078 pipelined prompt experts are being
  MAINLINED upstream**: isolated gu −24% at 4,096 rows; a live 4K-prompt
  cell +40% prefill (noisy). Our 013-zprompt carries the fork's 0078 —
  at the next bump upstream's maintained, contract-gated version replaces
  our hand-port (one fewer member to re-anchor) plus the newer SM121
  pipelining. The #1143 ask is being answered through this line.
- **#4565 MERGED 2026-11-24** — `TF_GLM_WIDE_EXPERT_TILE`: 17+-row
  windows (a DFlash2 block 16 + pending row) re-read the routed-expert
  down weights under the wide tile; bit-equal; the decode A/B (kill
  under +1%) is still to run. Free at the next bump.
- **The rows store (#1411, in Unreleased)** — `--learn-conversations`
  keeps conversation states on disk through evictions and restarts (the
  resume-after-eviction class our record measured at ~1.4 s); **#4694's
  cancel-keeps-prefix** and **#4856's flush retain count** complete the
  resume bundle. Fold all three at the next bump.
- **#4573 (`TF_GLM_PRICED_WINDOWS`)** — measured DFlash2 window prices +
  cost-derived width; the upstream-shaped answer to our standing "depth
  should flex" watch item; the kill bar is stated (+3% or drop).
- **The RECALL receipt question RESOLVED by upstream's own data**: our
  RECALL=0 default is VALIDATED — #4247's lever table measures the copy
  continuation as a NET LOSS on code prompts when present
  (`TF_GLM_NO_COPY`: +4.2-11.2% on code by REMOVING it), and the copy
  proposer is opt-in on our serve (the RECALL flag, default 0). The
  unmeasured-here suspicion closes: the mechanism hurts on code on the
  builds that carry it; our default already avoids it.
- **Gated out, confirmed**: #4541 (`TF_GLM_PREFILL_SHARED_ONCE` — the
  PR's own scope line excludes EXL3), #4695 (skip MTP prompt history —
  our 002-exl3prompt already carries it), VISION_FUSED (bit-unsafe),
  pair-experts (the EXL3 gate), L2PF (flat at our instrument — Mia's
  new default flip on their fork is their posture, our instrument
  governs).
- **The single-vs-team trap (Anantus)**: at c4 speculation-on/off are
  EQUAL on their 4xGB10 rig — our shape sits at the break-even; worth
  ONE order-matched arm (drafts-off at c4) inside a window staged in
  that neighborhood, not a dedicated window.

**Watch list additions (no window owed until they land)**: the #4247
prefill lever PRs one at a time (SOLO_TO_START −4.14% cold 8k, the
one-pass prompt pipeline −4.7/−5.8/−6.5% at 8k/32k/120k on their TP=3
build); the Qwen DFlash2-graphs landing (#4516, MERGED — the precedent
for a GLM drafter-graphs PR: "over a hundred small launches per round"
captured); #4559's hc_shared_fn (our ncu census measured hc_partial
p50 104-115 µs — same neighborhood as our hc-fuse design, smaller
surgery); #4514's native-FP4/FP8 expert conversions + stages3; #4809's
keep_seqs (the slot-reuse zero-fill + prompt-copy at 524k); Mia 1104's
patch 0014 (the DFlash2 selector skips out-of-vocabulary candidate ids).

**The #4493/#4619 pair-experts scoping (round 160, 2026-11-23 — the
measured datum for upstream's own claim)**: the v1.3.4 release's
claimed +15% prompts at 2K / ~+5% at 8K/32K on two GB10s was measured
on the **NVFP4 route**, and the release's own code scopes it that
way: the engagement gate (`cuda_forward_pair.zig:42`, shipped in
v1.3.4) requires `m.exl3 == null and m.routed.format == .nvfp4`, and
the paired kernels route 128-pair NVFP4 expert items
(`cuda_experts.zig`). On an EXL3 checkpoint the pairing cannot
engage — our order-matched A/B (default(1) → TF_GLM_PAIR_EXPERTS=1 →
default(2), campaign-20261123-075710) measured the ON arm at 0/9 pp
cells beyond ±5% against the bracketing defaults, witness identical
on all three arms. Nothing to adopt on the EXL3 line by construction;
the number stands as upstream's own data for the NVFP4 repo's users.

The open PR field, by front:

- **Front 2 (prefill)**: **#1176 — qwen CUDA: `--prompt-precision int8`, prompt matmuls
  on int8 activations (cold prefill 20–27% shorter)** — a measured prefill mechanism on
  the other MoE family; a glm port candidate if our router patch lands and prefill still
  lags. **#1228 — preserve completed CUDA prefill across cancellation and retry** —
  robustness of prefill work, worth watching.
- **Front 1 (concurrency/round economics)**: **#1168 — qwen CUDA: decode attention on
  tensor cores (fp8 and bf16 caches), decode after long prompts** — our kda+mla are 40%
  of a verify round; a glm port candidate. **#1171 — qmmf half tiles for decode calls
  whose 64-column grid leaves SMs idle** — same family of fix. **#1155 (Flash Next's
  shared-round batched drafting) closed UNMERGED**, but its maintainer fix-ups
  (`c4d36404c`, "the shared pass's helpers split out") landed pieces — the mechanism
  precedent our glm ask can cite.
- **Front 3 (memory/paging)**: **#1163 + #1211 — glm/cuda: KV pages from the core pool**
  (`TF_KV_PAGES`). Today every
  stream holds a whole window (3.61 GiB of fp8 latent cache at 524288) and the
  admission refusal's math follows; with paging, streams take 512-row pages from the
  core pool and kept states hold only rows up to their position. **At TP=2 the default
  (`auto`) keeps a window per stream — `TF_KV_PAGES=on` opts us in.** If it admits
  6+ streams at 524288 and the concurrency curve changes, both the ladder ceiling and
  the cliff get re-measured. Heads live on Bizuayeu's fork:
  `Bizuayeu/TensorFold` @ `87e4417ebec6` (`pr/glm-kv-pages-r9`, stacked on #1163).
  Our prepare already takes `TF_REPO`/`TF_COMMIT` overrides — buildable and
  qualifiable as-is, and `config.sh` now forwards `TF_KV_*` to both ranks.
  **Measured on the branch head (2026-10-23, round 9): paging works on the bf16 KV
  path only — the engine exits at startup on `--kv-cache fp8` × `TF_KV_PAGES=on`**
  ("fp8 keeps a window per stream"), so every fp8 KV cell refuses. Under paging the
  engine admits 5, 6 and 8 streams at 524288 with the pool fixed at ~one full window
  (1028–1032 pages, ~6.4 GiB, demand-allocated, ~220 MiB fixed per stream) — depth ×
  streams is the pool's budget, not per-stream windows. All §2 gates PASS on paged
  bf16; the bench favors paged-bf16 over the fp8-window config on every row (+5–9%)
  and the solo row reaches production parity — but without fp8 KV it cannot displace
  dense4fp8 as the serving config (a full-depth stream costs 2× and the pool caps
  deep concurrency at one window). The upstream ask this feeds: **paging × fp8 KV
  for glm/cuda** — with fp8's halved bytes under the pool, a paged config could
  serve deep streams AND high concurrency at once.
- **#1080 — long-prompt prefill 5.4×** (qwen CUDA family): 128→4096-row chunks,
  tensor-core prompt attention on e4m3 rows, and v0.6.6's delta-rule chain —
  75,616 tokens to first token in 144.5 s → 26.9 s on one RTX 5090. Our engine's
  "prompts in passes of up to 2048 rows" and production's +49% prefill lead sit
  exactly in this PR's blast radius. Qwen-targeted today (`BobClawblaw/TensorFold`
  @ `12f8a9c40d53`); a glm/cuda port is the watch item.
- **#1215 — round-class GPU timers** (`TF_Q27_PROFILE=1` logs each round's class GPU
  times, replies carry `gpu_seconds`): the instrumentation pattern our concurrency
  diagnosis wants — route / experts / dense-attention / **drafter** per round. If
  TF_GLM_PROF lacks class timers, this is the shape of the ask.
- **#1079 — DFlash2/lanes decode +9–15% (qwen27) — TESTED HERE, A WASH, DROPPED**
  (2026-10-23, `campaign-20261023-185520/`): the staged patch passed all §2 gates
  ("replies unchanged" holds on our model) and then moved nothing — solo d0 +3.3%,
  solo d4096 −8.6%, rest ±2%. Lesson recorded: **our gates are the "replies unchanged"
  instrument, and the A/B — not upstream's numbers — decides keep-or-drop.** Receipt in
  patches/README.md.
- **#1143 — Flash Next: NVFP4 experts on prompt tiles, decode-form sums, bit for bit** —
  the expert-batching-in-prompt-passes mechanism our prefill gap wants (prompt chunks
  here are 90% router+routed; the router alone is ~910 ms of a 1,892 ms chunk). Family-
  mismatched (Flash Next files) — the glm/cuda port of this mechanism, plus #1080's
  chunking, is the standing prefill ask upstream.
- (#827 — the lane backend, one stream per slot, on DeepSeek/Metal: the architecture
  direction for per-stream concurrency; not our engine today.)

**Plan this buys us:** (1) baseline `TF_GLM_PROF` concurrency diagnosis on the current
build, then (2) build the `pr/glm-kv-pages-r9` head and re-run the campaign against it —
admission (does 6 fit now?), the §2 gates on paged KV (exactness first, as always), and
the throughput curve. The engine code itself stays upstream's; our job is the
qualification receipts.

- 2026-10-27 — **the cross-request prefix-cache gap (TTFT-at-depth), as upstream data** (found
  reading v1.1.6 at `eea9dc9c`; nothing posted upstream): the native engine's prompt cache keys
  states at conversation-structure marks only, and `server/chat.zig` populates `shared_prefixes`
  from the system prefix alone (three cuts at system_len−2048/−512/system_len). Cross-request
  shared prefixes inside user content therefore always re-prefill (linear TTFT), where
  block-level prefix caching (vLLM-APC-style, and our production's python engine) reuses them.
  The span machinery is not a blocker (spans are token-derived); #1321 covers only simultaneous
  arrivals; the `--learn` imprint path exists but is fed only system cuts from chat. A
  grid-boundary marks policy for long prompts is the natural upstream-shaped fix.

- 2026-10-27 (evening) — **v1.1.7 released (2026-10-27, daily cadence: 1.1.5→10-25, 1.1.6→10-26,
  1.1.7→10-27); 120 commits on main since our pin (`eea9dc9c`), 57 in the release**. GLM-relevant:
  in v1.1.7 — a prefill diagnostic (`--prompt-precision int8` fallback counting), the grammar
  compiled once per request, a streamed-tool-call XML newline framing fix (marginal tool-eval
  relevance); no GLM/CUDA perf headline. **Post-1.1.7 on main (unreleased) — the item that aims
  at our line: #1430/#1449 `TF_GLM_INDEX_CUDA=1`** — a prompt chunk's DSA indexer in two dedicated
  CUDA kernels, byte-equal (the kernel contract: byte-equal, stable across repeats, same reply
  tokens), opt-in, `families/glm/cuda_forward.zig` + `cuda_index.zig`. **Upstream's GB10
  measurements: cold-prompt first token 2% sooner at 131k, 9% at 524k, 16% at 1M.** Also on main:
  the prompt cache's find() walks a longest-first index and uses extension links instead of a
  whole-store scan (lookup speed; the MARKS POLICY is unchanged — our round-34 cross-request
  prefix diagnosis remains unfixed upstream and stays our patch candidate), the spill/rows-store
  write-behind + read-ahead work (#1464), Flash Next/Mac items that don't apply.
- 2026-10-28 — **#1449 verified on our hardware, and the depth curve transfers**
  (`campaign-20261028-113509/20-indexdepth.md`): at upstream's own first claimed point
  (131k) we measured **−2.6%** cold-TTFT (claimed −2%); the ladder up to 393k reads
  −2.7%/−3.6%/−4.5%/−5.5% with the flat-ish on-arm marginal slopes (0.816→0.882) against
  the RISING off-arm (0.860→0.976) — cold prefill is superlinear at depth and the indexer
  kernels counteract it. Their deeper points (524k −9%, 1M −16%) sit beyond our ladder;
  our extrapolation at 524k is ≈ −6.5% — same direction, smaller at our depth. Loading,
  decode, and short-prompt TTFT are unchanged (the knob is prefill-side only). Banked as
  an ADOPT-PENDING-GATES (one gated serve owed before our config default flips).
- 2026-10-28 (later) — **the gated serve ran: ADOPTED.** `campaign-20261028-141916/
  22-ixgates.md`: §2 gates ALL PASS under the knob (the byte-equal contract shown on our
  serve), the duel within noise of the v1.1.8 references. Our config default is now
  `TF_GLM_INDEX_CUDA=1`.
- 2026-10-28 (later) — **two upstream-bound data points from the same window**
  (`campaign-20261028-141916/23-gibdisc.md`, `24-spillgib.md`): (1) **`--spill-gib`
  refuses GLM-5.3-Flash outright** — the flag's own words: it "keeps evicted states on
  disk for Nemotron, the Qwen hybrids and Flash Next only on CUDA". The #1464 spill work
  does not cover GLM yet; the churn-heavy agentic pattern on GLM has no disk fallback.
  (2) **`--prompt-cache-gib` did not size the kept-states store on our GB10 serve** —
  GIB=16 → the store read 2.6 GiB with default-identical counters (behavioral, round 47);
  GIB=10 → 2.5 GiB (round 48) — the engine's own default figure either way. One open
  read: whether a smaller CONTEXT frees the budget (one cheap serve, queued).
- 2026-10-28 — **the resume-cost gap is architectural, and the engine already carries the
  remedy shape** (source read at v1.1.8, `zig/src/families/glm/kept.zig` +
  `core/prompt_cache.zig`): the GLM family's prompt cache resumes by COPYING the whole
  kept state back into a stream's pools (`copySnap`), while the engine also carries a
  paged prompt store (`prompt_radix.zig`, `rules.paged` — remap-style resumes) that the
  GLM family does not wire (`engine_paged=false`; the snap_* decls never set paged). The
  python 0.6.x engine's block cache remaps pages (production's 65 ms resume at 7.2k
  tokens vs the native line's ~1,434 ms — measured rounds 43–45). Data point for
  upstream: wiring the paged store for the GLM CUDA family (the backend's page-ownership
  callbacks) is the path to production-class resume times on the native line. Nothing
  posted upstream.

## The Mia 1104 recipe re-read (the (user) 2026-11-27 question; the fourth read of this repo)

**MiaAI-Lab/GLM-5.3-Flash-DGX-Sparks-1104** (the sibling two-Spark recipe,
TensorFold **1.1.9** `f350cd3e` + **121 engine patches** — a DIFFERENT
engine lineage from ours: their pin predates the PDL/1.3.x
reworks; ours is v1.3.6 `f56b1420f` + 17 members): moved to TP=4
(four Sparks on a ring or a switch), a cache-first memory plan,
KV sharding at TP=2 (their 0114, toward upstream #1431), the
#2257 32-row verify windows (their 0115), the L2PF weight
prefetch (their 0117, built into 1.3.0+ upstream), and a large
agent-traffic surface (the tool-call guard 0111, EXTRA_EOS 0120,
THINK_OFF_SPLIT 0121, the effort-line template 0121, DFlash2
selector crash-fixes 0014-0016, learned conversations 0113,
CONTEXT=auto, PROMPT_CACHE_MIN_GIB). Last commits 2026-11-21;
their commits carry Claude co-authorship — an agent-maintained
recipe like ours.

**Every perf lever they name is already IN our promoted tree** —
most through upstream absorption, some through our own store:

- The #2257 32-row verify windows: IN ours (their 0115 was a
  PORT of upstream #2257; upstream landed it at our pin's line).
- L2PF: IN ours (built into TensorFold 1.3.0+, upstream-side;
  our production boot line already prints `L2PF: 176 rows`).
- PREFILL_SHARE (their `PREFILL_SHARE=0.68` mixed-traffic
  fairness): IN ours natively (`TENSORFOLD_PREFILL_SHARE`,
  lane_host_env.zig) — our line can set it without a patch.
- The #2257-class wide verify: our store's 012 carries the
  32-row tile machinery on the EXL3 path directly.
- Their 0014/0015/0016 DFlash2 + KV-shard fixes: ported FROM
  the same upstream commits ours absorbed at v1.3.0-1.3.6; our
  pin's dflash.zig carries the vocabulary check (their 0014's
  fix) via upstream's `checkTokenIds` (`927e5d2bb`).

**Nothing actionable for the perf plan** — their speed work rides
a different engine lineage (1.1.9 + 121 patches vs our v1.3.6 +
17 members) and every lever they measured is already present on
ours through upstream or our own store. Their KV_SHARD (their
0114) is a genuine exception: upstream #1431, NOT in our tree —
but their own measurement on the pair (their 2026-11-07 entry)
was DECODE NEGATIVE (-1.6% at one stream, -3.6% aggregate at
eight) with the gain being pool TOKENS (2x) rather than speed.
Our line's 512k windows and the round-160 evidence on the KV
pool make it a memory-lever, not a speed lever — watch if a
long-context load-out (more streams at depth) becomes the
user-visible need; then it is a port from upstream #1431's
direction, not from their recipe.

**The agent-traffic surface is their genuine gap vs us** — items
we do NOT carry and they do: the tool-call guard (0111/0116),
EXTRA_EOS (0120), THINK_OFF_SPLIT (0121), the effort-line
template discipline (their QA 79.3% -> 86.0% measured), and
CONTEXT=auto / PROMPT_CACHE_MIN_GIB start-time guards. These are
SERVING-QUALITY items (agent-loop robustness), not engine-perf
items: the value gate for any of them would be agent-loop
failure rate, and the round-163 discipline says name the
user-visible number first. WATCH TRIGGER: if agent-loop
malformed-tool-call or double-turn failures appear on OUR line,
their 0111/0116/0120/0121 patch set is the first place to look —
the port cost is small (each is opt-in, byte-identical when off)
and each carries its own host tests.

**Their correctness-fix discipline is the transferable practice**
(not their patches): three crash fixes (0014-0016) were found,
verified on the sibling kit, and shipped with byte-identical
off-state guarantees and host tests — the same shape as our
store's round-trip + compile gates. Their CHANGELOG's
"measured, traps and retractions included" record (RESULTS.md)
is the same discipline as our DELTAS/LAUNCH chain.

## Watch history

The dated release reviews, community sweeps and upstream-watch entries moved to
[docs/watch-archive.md](watch-archive.md) — one entry each, immutable once written.
The living watch state is this file's top; the LAUNCH log cites receipts.


## The 2026-11-12 evening deep read (the (user) horizon review; the read-only sweeps, verified hands-on)

**Upstream (ashhart/TensorFold)**: main moved twice past the morning snapshot
— `6c5cef8941` now, **137 commits past v1.2.7**. No v1.2.8 tag, no release
commit staged. **#2843 MERGED at 13:33Z today — CUDA EXL3 grouped experts
launch and size storage at the caller's tile/pair count** (fixes #2823): the
shared EXL3 grouped path launched its decode grid at the 64-row prompt tile
while decode/verify route at 16 — **three quarters of the decode grid's
workgroups exited at once** — and pair storage was sized 4× a step's need.
Bit-equal outputs, the host steps pass; the served EXL3-MoE check (Qwen
3.6-35B) is still "to run" per the body, but the merge already carries it.
This is our line's kernel territory: free in the next release. #2673 (the
dense-GQA CUDA engine) also merged today — not our MoE path. **#2856
rebased onto today's main and flipped dirty→clean; the review fixes are
in; only the `glm-mtp-shared-check` device check remains before landing**
— and its TP=2 receipts are ALREADY ON THE RECORD (the 2026-11-11 07:03
comment, two GB10s, NVFP4+MTP: tokens equal 52/52; four-stream chat
+19.3/+19.6%, code +7.2/+7.8%; one stream level; prompt level). #2852 is
unchanged (clean) but rides the
maintainer's CI train #3056. **New on our line's radar: #3064/#3062
(explicitly paged FP8 KV for GLM CUDA — OUR adopted mode becoming a
first-class upstream path; implementation done, qualification open),
#3027 (full-prefix repetition penalties), #2894 (NVFP4_NZ5), #3063 (the
full GLM-5.3 on three GB10s), #1583 (the Apache DFlash2 drafter load).**

**The community**: **kindlingai's gr8 is the first real ease-of-use
competitor** — a from-scratch CUDA engine (no vLLM/PyTorch at serve time),
v1.0 released TODAY, 74 stars, one-command Docker for 1-6 GB10s, GLM-5.3/
Flash/DS-V4.1-Flash from their own exlr8 v2 weights. Their 2-box Flash
card: decode 76.5/41.8/93.1 tok/s, concurrent 55.1/70.3/82.9 at 1/2/4,
2.09M-token pool, 25 s warm boot — receipts published, MTP=3 waterfill
drafting (+10.45% pooled concurrent). The honest edges: **no TEB-equivalent
quality evidence published at all**; max per-request context **measured at
262,144** (their 1M path is experimental CP-KV); the exlr8 card's own
warning says the trellis values are E4M3-rounded at encode — a stock EXL3
decoder reads measurably worse weights from the same bytes (format-hostile
to our checkpoints). technigmaai's TEB leader is static since Oct 18. The
thread's new MRCR@400k result (TensorFold 18/34 vs exlr8-vLLM 8/34 fully
correct, p=0.013) supports the TF-native direction at depth. MiaAI's fork
now runs to patch 0121; their 0100/0101 (cp-async stages, drafter knobs)
measured neutral per their own changelog; their 0115 (32-row windows) is
upstream #2257 — **we already mainline it free in v1.2.7**; their L2PF
(opt-in L2 prefetch, +2% one-stream, flat under load) is the one measured
port candidate of theirs. goshi's exporter now names three more native
GB10 engines (velo, flare, tandem) — the field is densifying fast.

## The 2026-11-17 first study: 0rand/glm53-tensorfold-spark (`main-0rand`)

**What it is**: a one-day-old single-author fork (four commits, all
2026-11-17) of the jayleaton-family stack — our patches README's rule-5
line, TensorFold **0.3.4-era** base, far behind our v1.2.9 pin. Its own
work: an **EngineMetrics/Prometheus patch (0710)** — engine-native
`tensorfold:*` request/token/draft counters, five latency histograms
(request/TTFT/prefill/decode/time-per-output-token), shared-KV-pool
gauges (mapped/free/retained/reservations/admission), RAM/SSD
session-store metrics, restore-source breakdowns; instrumentation-only
(no kernel/inference/format changes), CPU-regression-verified (361
passed) on a CPU harness — the README itself states this is not GPU
exactness/perf proof. Plus isolated image tags, a `prod.env` with a
**1.57M-token shared KV pool** at lowered guards (`MEM_GATE_GIB` 108→0,
`BATCH_RESERVE_GB` 11→2), `DEFAULT_EFFORT=max`, per-request context
configured at **1,048,576**, and ToolEval **Q1 93/100** (194/208,
v3.0.1.dev6, 104 scenarios, temp 0.3).

**Against our stack — verdict: nothing to adopt; one watch item.**

- Their Q1 **93/100** sits below our receipted **95/100** (197/208,
  hardmode, campaign-20261116-001527) on the same-scale battery; their
  c1 d0 decode **60.3 tok/s** and prefill ~1,268–1,536 vs our **73.1** /
  **1,528** (directionally informative only — different forks,
  instruments); their P7 shows **c4 collapsing at depth** (d8192 c4 =
  25.0 tok/s) where our c4 is receipted ~167 — their four-way
  concurrency is their config's weak spot, the opposite of ours.
- **The 1.6M pool / lowered guards / 1M context: not carrying.** Outside
  our 524,288 hard boundary; our fp8 paged pool is already token-wise
  larger (~2.1M tokens, 4,100 pages × 512 rows, 13.61 GiB/rank); their
  own README disclaims worst-case safety and per-knob attribution.
- **Image-tag isolation: not carrying** — our intent-keyed ports +
  container names + the `PATCHES` knob solve separation more strongly.
- **Base patches 0640/0650** (thinking alias; keep earlier reasoning in
  prompt): new to our stack but unmeasured even on their side against
  cache reuse; watch only if agent-loop quality failures appear.
- **Watch: patch 0710 EngineMetrics.** The genuinely new idea. The port
  against our v1.2.9 tree is a rewrite-shaped port (hundreds of commits,
  other module layout), and the value gate would be instruments-quality
  rather than a user-visible number. Queue trigger: a concrete instrument
  gap where our goshi `/metrics` surface cannot answer a question (e.g.
  a KV_SHARE or resume experiment we cannot see inside). The attractive
  pieces: KV-pool occupancy and restore-source/restore-latency counters.
- **Notable**: their metrics contract names **Gilesco as a secondary
  reference** — our line is being cited by the community. Recorded as
  data; we post nothing upstream.
- Their README is unusually honest about its own evidence limits (same
  style as ours) — worth re-reading if it grows A/B'd engine changes;
  its one-concern-per-patch style would port into our scheme naturally.

## The v1.3.8 shared-expert overlap defect (found 2026-12-02, round 177;
## the fourteenth bump's regression; upstream report written HERE, never
## posted upstream)

**The finding**: TensorFold v1.3.8 (`fb00ac31`) degenerates on
GLM-5.3-Flash EXL3 CUDA — reasoning loops (`2PR_4_4_4…`,
`already already…`), content empty, deterministic across runs —
while the same engine + store is bit-exact on v1.3.6-era decode
(the witness `80cc3802…` IDENTICAL through the thirteenth bump).

**The carrier, bisected to a commit**: upstream's shared-expert
overlap with the direct FP32 slot rows (`c17cf159d`) —
`separate()`/`combineShared()` changed the fp32 slot-sum order in
the MoE combine; deterministic corruption amplified through 80
layers. The bisect matrix (all on the pristine v1.3.8 engine, our
checkpoint, no store):

- `GATHER_POST=1 SHARED_EXPERT=1` (upstream defaults): degenerate.
- `GATHER_POST=0 SHARED_EXPERT=0`: coherent, bit-exact witness.
- `GATHER_POST=0 SHARED_EXPERT=1`: degenerate — **the necessary
  knob is `TF_GLM_SHARED_EXPERT=0`**; the fused gather post
  (`f8efd2e7b`) is exonerated as sole carrier.

**The restore cost**: the knobs gate BOTH the defect and the
fork's moeside side-stream (+3% steady state, round-135 receipt) —
one field in the union; the restore config gives that up (the
v138cand bracket 73.1/75.9, mean 74.5, −3.6% vs the decode anchor
77.3).

**For upstream** (if they ever see this): the overlap's
`combineShared()` fp32 accumulation is order-sensitive against the
direct-slot rows on sm_121 with 4-bit EXL3 grouped experts; a
compensating reorder or a knob default flip would restore the
+3% without the loop. We post nothing; this section is the
receipt (campaigns 20261202-125123/-131323/-132830, LAUNCH rounds
166–179).

## The giant-cell crash attribution (the round-200 A/B,
## campaign-20261208-172028): the store's fp8-pages + kept-state path,
## NOT upstream

The needle's 522K column crashed the engine four times this week
(parallel 2, parallel 1 twice, and a third sequential instance in
the bisect's store arm) — the A/B attributes it: **the pristine
v1.4.0 arm (no patches, upstream bf16-pages KV) ran the same
522K column 5/5 CLEAN with zero CUDA errors** — at HALF the pool
size (2,213 pages vs the store arm's 4,362), so memory pressure
is exonerated too. The promoted store arm crashed at d50% its
third time (the same `CUDA_ERROR_ILLEGAL_ADDRESS`, grid
2048x32x1, both ranks). The boundary shifts one cell later on a
fresher kept-state store (d25 on a full store, d50 on a fresh
one) — the signature of a stale-state interaction on the fp8
page path, not a capacity or concurrency one.

**Finding quality for upstream** (data, not filed — the no-
posting rule): upstream's bf16-pages KV survives back-to-back
~432K prefills with kept states; our fp8-pages marriage's
page-table path does not when kept states accumulate. The
suspect class is the same one our own 006-selist-fix was (the
E4M3 page tables bit-clean while pages allocate in order,
corrupting once they recycle — the marriage's later page
lifecycle). The bisect CLOSED (round 201, campaign-20261208-182617):
**arm 3 — the full store with the fp8-pages path OFF (bf16 KV)
— ran the same 522K column 5/5 CLEAN with zero CUDA errors.**
The three-arm table: the store+fp8 crashed three times, the
pristine+bf16 and the store+bf16 both 5/5 clean. The fp8-pages
marriage's E4M3 page path carries the defect; the other 16
members and memory pressure are exonerated. The marriage is
this line's own composition (Mia's 0017-0025 adapted; upstream
refuses the mode) — the finding is the receipt for WHY the
upstream caution may be warranted, and the fix path is ours.

**The upstream #3064 closure, read in full (2026-12-08)**: the
PR that would have made fp8-on-pages first-class (gilp456,
2026-11-12..17) was closed by the maintainer on POLICY —
"TensorFold takes no lossy weight or cache formats, even as an
opt-in; we want the full quality of the model in every reply"
(#3064's closing comment, 2026-11-17; restated at #4107,
2026-11-22). The legacy `--kv-cache fp8` flags (GLM, Qwen 3.5)
predate the rule and still exist in main at v1.4.0 (our bisect
ran the pristine arm's fp8 mode live) — but no NEW fp8 path
will ever be accepted, and the old ones are slated for removal.
Consequences recorded: (a) the marriage is PERMANENT — no
upstream fix for its page-lifecycle defect will ever arrive;
(and on 2026-12-09 we fixed it OURSELVES: the giant-cell d50
crash was never the fp8 page bytes — the giantshare A/B named the
SHARED-PAGE kept-state store path the actor, the copy-out shape
never faults, and the sharequal battery qualified the copy-out
mode end to end with the needle 20/20 at 100% including the 522K
column; the copy-out default is promoted — the fp8-pages marriage
now has a receipted-clean kept-state lifecycle);
(b) if a future release removes the legacy fp8 base, our
rebase surface grows; (c) the #4107 thread carries independent
fp8-page-path bug prior art from BadAd84's Flash Next port —
including a boot-time cache-buffer byte-size assertion that
caught a constructor building bf16 while the memory line priced
fp8 — a candidate instrument for our giant-bisect follow-up.

## The recipe scan (the (user) 2026-12-09 ask: five GLM-5.3 2-GB10
## recipes reviewed for anything we could incorporate)

The repos: MiaAI's -EXL3-2x- recipe, MiaAI's 1104 sibling, kindlingai's
gx10, Enntity/sparkglm, Alexbob0's zig-2x recipe. Three were already in
the table/queue (the Mia pair, kindlingai); two were scanned new
(Enntity, Alexbob0). The verdicts:

1. **Alexbob0/glm53-flash-tensorfold-zig-2x-dgx-spark — the closest
   sibling and the one real find.** A 6-day-old repo, 8 engine patches
   on a post-v1.3.8 main commit, closely derived from the Mia 1104
   lineage but on OUR engine line. Genuinely new to us:
   - **THE EAQ DENSE V3 LINE (their 0001 + 0006 + the HF pack + the
     quantizer)** — the DECISION BRIEF is written:
     docs/DECISION_EAQ-dense-v3.md (three options; the desk recommends
     measure-only). A sequential-calibration dense-projection quantizer
     — all 119 ungrouped dense projections at 8 bpw, 197 grouped at 6,
     calibrated on 327,680 real tokens; BF16-parity NLL 1.50665 vs Q8's
     1.50609 (0.12σ), HumanEval 96.0% on 860 samples, and their
     quality.py 0.74507 BEATS their own Q8 reference. Shipped as
     `BobAIDigger/GLM-5.3-Flash-Dense-EXL3-K6-TensorFold` + a
     reproducible exllamav3 quantizer script. Upstreamed as
     **ashhart/TensorFold PR #6249 (OPEN)**. Our desk-check: v1.4.1 has
     NO EXL3-dense-projection loader (the DSV41 dense-EXL3 work never
     went GLM) — this is a real engine capability we lack. The value
     question: a quality lever on the dense projections the whole
     depth-ladder instrument would read; the trade is +memory on the
     dense side and ~3.5% decode on their own protocol read. The
     decision fronts the user (a store-member-class adoption).
   - Their three upstream PRs (#6250 fp8-pages, #6251 vectorized keys +
     absorb-MMA) overlap what our v1.4.1 already ships — upstream is
     converging on our shape through THEIR PRs. Recorded as data.
   - Their knob list desk-checked: `TF_GLM_DRAFT_CONFIDENCE=0.7` is
     ALREADY our engine default (environment.zig:275 — "default 0.7 on
     CUDA"); `CHUNK_SOLO` is Qwen35/FlashNext-scoped (no GLM knob);
     `TF_GLM_COPIES` exists (priority_copies.zig — an unqualified-copies
     opt-in, default off, drafts-gated); `TF_GLM_PROMPT_TAIL` exists but
     is xpu/qwen27-scoped. `TF_GLM_CHUNK_SOLO` and the E-core preset are
     the only candidates, both weak.
   - Their effort-line template surgery: our round-74 effort-tail
     template already emits the effort line conditionally — redundant.
   - Their worker image-sha drift check: our ENGINE all-gathers its own
     binary sha at rank start and refuses a mismatched pair —
     engine-native, already stronger.
   - Their SMOKE_TEST pattern: **ADOPTED** (the boot smoke staged in
     start.sh this sitting — one greedy probe after /health whose
     content sha must match the witness 80cc3802…; the wrong-config
     serve class from the round-202 cont. 13/14 voids now dies at boot).
2. **MiaAI 1104 — the 2026-11-18 inventory is still complete.** They
   moved to TF 1.3.0 (`81de26f6`) with a 16-patch stack since; their
   0014 (the DFlash no-winner guard) is IN our v1.4.1 upstream
   (dflash_select.zig carries the exact skip); 0015/0016 are
   KV_SHARD-scoped (we do not shard). Their issues: #32 (thinking-off
   garbage at ~620K tokens) does not reproduce at 200K on OUR line
   (a live probe answered coherently) — AND their failing case is
   619,938 tokens, past our 524,288 window entirely; the class can
   only matter to us if the window grows. #50 (the /v1/models efforts
   mismatch): our serve's shape does not carry the
   default_effort-outside-list defect they patched. #54 (L2PF
   default-1 on 1.3.0): matches our own receipt (L2PF active at GB10
   defaults, value ~zero at our shape). #56 (CONTEXT=auto scope):
   their quality tooling, not a serving lever.
3. **Enntity/sparkglm — a DIFFERENT engine (Atlas, NVFP4, 1M ctx), the
   value is in its measurement/ops discipline, not its perf numbers.**
   Their own Dec-1 head-to-head CONFIRMS our lineage's strength:
   TensorFold won short-code concurrency C4 (+11.2%) and C8 (+10.6%)
   and C1 TTFT against Atlas on the same boxes; Atlas wins cold
   prefill ~2.3× (NVFP4 hardware FP4 vs EXL3 software-unpack — a
   weight-format consequence, no config fix on an EXL3-only line) and
   boot (40 s vs 83 s). Adoptable items desk-checked:
   - **The staggered-arrival instrument** (4×16K requests 1 s apart,
     wall + per-stream TTFT + the longest visible gap): measures
     decode-under-prefill interference — the ECOSYSTEM item-2 watch
     (prefill fairness) named exactly this measurement as its
     instrument and we never built the lane. The strongest
     measurement candidate; the value-if-yes is a measured
     decode-under-prefill number for OUR line (potentially a measured
     upstream ask).
   - The GID env pair (`NCCL_IB_ADDR_FAMILY=AF_INET` +
     `NCCL_IB_ROCE_VERSION_NUM=2`): desk-checked — fixes the
     Mia-launcher's NCCL-transport GID problem; OUR engine resolves
     the RoCE v2 IPv4 GID natively by sysfs scan (roce_verbs.zig:153)
     and both rails come up (the boot line: 2 HCA(s), 2 stripe(s) a
     peer). The NCCL fallback is cold on our line at 2 ranks — a
     hardening note, not a window.
   - The clock-cap start gate (verify-then-serve): no local failure to
     point at (the W44-class power-off is the skill's case history,
     not ours); park as a hardening note.
   - The docker `--memory 114g` cgroup OOM guard: belt-and-braces —
     our engine's admission arithmetic (the #6975 work) refuses by
     name BEFORE the cgroup would kill; park as a note.
   - DSpine2 (γ=16 drafter, +17.8% structured decode on their
     engine): license-gated (cc-by-nc-nd-4.0) AND engine-side
     acceptance unproven on TensorFold's DFlash2 path; the value
     question would need its own brief.
   - Their engine concepts (the prefill scheduler trio, the
     prefix-cache write floor, the packed SP gathers, live-width
     verify pricing): Atlas-side implementations; recorded as ideas,
     not ports.
4. **kindlingai/glm-5.3-flash-gx10 — ARCHIVED 2026-12-03.** The vLLM
   recipe is declared legacy; the successor to watch is their gr8
   EXLR8 2-box recipe (`glm-5.3-flash-exlr8-2x-spark`, no vLLM). No
   new commits since ~Nov 20. The TP=2 comparison row: we lead on
   needle depth (20/20 incl 522K vs their 6/6 at 128K max), load wall
   (83 s vs ~180 s) and longest request; their C1 structured decode
   (94.7) is a different protocol, not dimension-matched. Their
   vLLM-agnostic items desk-checked: RecoverSSM (one saved KDA state
   per request) is vLLM/EXLR8-side, not an upstream TF concept; the
   weight-snapshot restart idea is superseded by our digest-cached
   load (the tensorfold-cache mount: the byte-verify skips on a warm
   start — our boot log reads `0.0 GiB read in 0.1 s, 55/55 cached`);
   the `gate/longreply.py` drift instrument is a cheap borrow
   candidate beside the staggered-arrival lane; the KDA-block-size
   chunk-cap caution and the `GPU_MEM_UTIL` 0.90-wedges corroboration
   are recorded cautions, both already honored by our line's own
   receipts.
5. **MiaAI -EXL3-2x- (the v0.6.0 fork) — desk-checked against our
   v1.4.1.** The A1 cold-start loader fix: CLOSED — our native Zig
   loader already reads direct past the page cache (the boot line:
   `weights: the layers read direct, past the page cache
   (TF_LOAD_DIRECT)`; the digest cache skips the byte-verify on a warm
   start: `0.0 GiB read in 0.1 s, 55/55 cached`). A2 MULTI_DEPTH=joint:
   CLOSED on their own receipt (upstream never took it; their
   maintainer kept `policy` after two independent repeats read
   −1.6%…+2.4%). A5 the GIL/restore fixed-cost items: CLOSED
   (Python-era-specific; our engine is Zig with no python
   pre-admission). A8 the kept-state reserve erosion: SOLVED BY THE
   COPY-OUT SWITCH ITSELF (their erosion was the shared-page device
   reserve; our store is host-side). The OPEN candidates with value
   questions at our shape:
   - **A4 `PREFIX_WAIT`** (a request whose prefix another request is
     still prefilling waits instead of re-prefilling; their six-agent
     read: wall 47.0→14.7 s, re-prefilled system tokens 60,160→0): no
     prefix-wait admission path found in our v1.4.1 — the value
     question is the duplicate system-prompt prefill cost at N
     concurrent opencode sessions. A measurable phase.
   - **A3 the fork-sharing block store** (NVMe blocks named by
     lineage hashes, shared across forks, resume after `kill -9`):
     our copy-out store is host-RAM and the cross-restart resume is
     receipted COLD; the value question is opencode-session survival
     across the window flow's restarts (production restarts on every
     window entry/exit).
   - **A10 the unterminated tool-call probe** (their #248: a `<tool_call>`
     that never closes decodes to max_tokens with no deltas): a cheap
     probe on our line; distinct from the round-142-145 tool-guard
     assessments.
   - A6 draft-prelaunch, A7 the BadAd84 kernel class: their wins are
     at 300-590K on THEIR fork; our depth ladder + the 522K column
     hold on v1.4.1 upstream — a round-timing check at ~500K would
     quantify any residual, gated on the byte-equal gate.

## The patch-value audit (the (user) 2026-12-08 question: do our
## patches still contribute, or are they redundant on v1.4.0?)

Every member of the store carries a RECEIPTED contribution — the question
is answered per-patch from the adoption and bump receipts, not from memory.
(The audit read the 17-member store of 2026-12-08; the eighteenth member,
023-launchsync, was adopted with the round-202 re-anchor and rides the
store inert.) The provenance: 11 of 17 port from Mia's fork recipes
(the RTX PRO 6000 recipe's series + the 1104 recipe), 3 are this line's
own fixes (005 pagerows, 006 selist, 011 zclose), 3 are ported from the
sibling recipe's ports of upstream ideas (010 tools256, 018 callquote)
— and 2 of the fork's own later fixes we independently pre-empted
(the Mia-0015 E4M3 pooled-keys `.logical` landed in our composed
marriage 2026-11-06, two weeks before their 2026-11-20 patch; the Mia-
0014 DFlash vocab check rides upstream's `checkTokenIds` absorbed at
our v1.3.x mainlines).

| Patch | Provenance | Receipted contribution | Status on v1.4.0 |
|---|---|---|---|
| 001-absorb-mma | Mia 0041 | +8.0% prefill, outputs bit-equal | load-bearing (the marriage's host) |
| 002-exl3prompt | Mia 0007+0008 | routed experts −28%; the prefill lever | load-bearing |
| 003-fp8-pages | Mia 1104 0017-0025, composed | fp8 KV on pages: 6,380 B/token vs 13,056 bf16 — the pool doubles; upstream still refuses fp8-on-pages | LOAD-BEARING (upstream has not landed the mode) |
| 004-packed-s2 | Mia 0009 | 1.07-1.09x on GLM's mm kernels | load-bearing |
| 005-pagerows-fix | ours | the pool page-rows fix (the canary) | load-bearing |
| 006-selist-fix | ours | the E4M3 selection-Table fix; the hardmode battery's 75→94 | load-bearing (a correctness fix, not perf) |
| 007-attnfetch8 | Mia 0005+0011 | decode dense chunks 58→35 µs, sparse 72→41-44 | load-bearing |
| 008-loaddirect | Mia 0006+0010 | the load wall 103→83 s | load-bearing |
| 009-moeside | Mia 0005+0011 | a MoE layer 70.6→60.6 µs (1 row), 96.5→84.9 (2) | load-bearing |
| 010-tools256 | fork 0110-class | the unoffered-tool-call loop fix | quality |
| 011-zclose | ours | the halt/self-improvement loop fix | quality |
| 012-zmoe-fuse | Mia 0031-class | c4 +4.2%, c2 +1.0%, ITL −1.5% | load-bearing |
| 013-zprompt | Mia 0078+0079 | gate/up 1.177x, down 1.161x, energy −9-10%/call | load-bearing |
| 014-zs2 | Mia fork | the prompt GEMM loads −8-12%/call | load-bearing |
| 015-zshfl | Mia 0081 | gate/up, down −14.0% at 1-32 rows | load-bearing |
| 016-zstep | Mia 0082 | the chain −6.9 to −14.5% at 1-32 rows | load-bearing |
| 018-callquote | fork 0103 | the quoted-call parse fix | quality |

The honest gap in the record: the crash class the needle's giant
cells exposed (the second ~432K prefill faulting with a grown KV
store) is UNRECEIPTED — no instrument on the line has ever run it
before this week, on any engine version. The needle522ab A/B (the
store arm vs the pristine arm) attributes it. The 017-topk4b sweep
cell is opt-in and out of the serving default.

## The v1.4.3 release check (2026-12-14; the newest upstream tag re-read)

**v1.4.3 published 2026-12-14 22:17 UTC** (release commit `d3229b7fd6`, cut
from main at `1ce28b9630`) — **1,099 commits / 269 changelog entries since
our promoted v1.4.2 pin** (`4781e283`). Read from the release notes
(read-only; no bump decision made this sitting). What bears on our fronts:

- **GLM TP=2 request-start snapshots with `TF_KV_SHARE`, `TF_GLM_DSA_COLUMNS=1`,
  `TF_GLM_PREFILL_TRACE`** and **DFlash2 draft rings under `TF_KV_SHARE`** —
  the store/snapshot territory our hostcacheval fix just walked. Our
  host-cache fix (the host-pinned kept-states store) was qualified and
  adopted on v1.4.2; the new snapshot work may overlap or improve it. The
  desk-read against v1.4.3's `cuda_native.zig`/`cuda_kv_pool.zig` comes
  before any bump window.
- **`tensorfold verify` CLI** — first-party sealed bit-exact token/logprob
  equivalence verification. Candidate replacement for the hand-rolled
  witness-sha gates in our batteries (the §2 gates keep their definitions;
  the tool could become the instrument).
- **Opt-in Blackwell SwiGLU/L2/PDL prefill controls; EXL3 mul1 4-bit prompt
  GEMMs; fixed-K grouped tiles** — perf candidates, but PDL hurt dense4 in
  our matrix and our TR3-4bpw checkpoint is the **mcg** codebook (the mul1
  GEMMs may be mul1-scoped — the desk-read decides before any window burns).
- **Fail-closed bulk RoCE collectives** — touches our CX7 gather path; a
  safety change to read before any bump.
- **`TF_DFLASH2_PRUNED_VOCAB`** (compact draft vocabulary) — could shrink the
  drafter's squeeze on the device budget that motivated the host cache.
- Not our shape: Flash Next CUDA TP=4, Qwen4-35B-A3B, Cohere ASR v2,
  Drama 3, DeepSeek-V4.1, ERNIE 5.5, Inkling 2, Hexagon Gemma 4.

**No bump decision**: production is healthy and receipted on v1.4.2 + the
18-patch store + the hostcache fix (live-verified). A v1.4.3 window, if
wanted, follows the standing protocol: the store replay re-checked against
the new tag, the §2 gates + hardmode + the needle on the testing serve,
production untouched until qualified.

## The v1.4.3 store-territory desk-read (2026-12-14; the bump window's
## first gate — read, not burned)

The two worktrees staged (`/tmp/tf-v142` @ `4781e2836f`, `/tmp/tf-v143` @
`d3229b7fd6`). The question: does v1.4.3's snapshot/store rework touch the
territory our hostcacheval fix just adopted on production?

**The host-cache knob SURVIVES intact**: `TF_GLM_HOST_CACHE` is still read by
`cuda_snapshot_pages.zig:12-14` (the same env read, the same comment), the
page store's `onHost`/`placeHost` path carries over, and
`cuda_memory.zig:91`'s `hostCacheBytes()` is unchanged — **the adopted
production flip (`TF_GLM_HOST_CACHE=1` + `PROMPT_CACHE_GIB=4`) has a
migration path on v1.4.3**; the knob is not deprecated by the release.

**What v1.4.3 changes in the territory** (the release notes' "GLM TP=2
request-start snapshots with TF_KV_SHARE" is real and substantial):
- `cuda_snapshot_pages.zig`: ONE new function, `Pool.moveResident()` —
  a full-bytes cut assembled from an older cut's lease (small parts) plus
  the still-resident slot (latent parts); error contracts
  `SnapshotSize`/`PastKept`/`NoSnapshotRoom`. It is the mid-session
  re-cut of a giant state without a full re-copy.
- `cuda_snapshots.zig` (+239 diff lines) gains the refs module
  (`cuda_snapshot_refs.zig`, new file) with `link()`/`pin()`/`unpin()`/
  `forget()`/`materialize()`/`residentEligible()`/`residentBytes()` —
  a reference-counted, resident-eligible snapshot table. This is the
  request-start snapshot machinery: states pinned while a session holds
  them, materialized back on demand.
- `cuda_copy_policy.zig`: copy drafts now REFUSE when `s.sampling != null`
  (sampled requests never copy-draft — a behavior change on the copy arm,
  not the store).
- `cuda_kv_pool.zig` and `cuda_memory.zig` themselves are UNCHANGED — the
  pool's page math and the memory plan our store replay touches are the
  same shapes.

**The store-replay risk read**: the 18-member store's touched files
(snapshot layout/pages/snapshots, copy_policy) are exactly the members'
assume-set for 005/006/022-era hunks — the replay WILL conflict there and
needs the conflict-by-conflict re-cut, same as the v1.4.2 rebase did. The
`moveResident`/refs work does not invalidate the host-cache adoption; it
complements it (a giant state can now move resident→cut without a full
re-copy, which is our resume path's cost center after the keep).

**No bump decision made** — this desk-read is the bump brief's evidence
base if the (user) asks for the v1.4.3 window.

## v1.4.9 released (2026-12-23) — the release check

- **v1.4.9** (`2e284b6f8`, 2026-12-23 08:49, **330 commits** since
  v1.4.8 — 3,204 files deleted: the dead-source cleanup removed
  134 orphan sources and 13 unwired islands, -33,863 lines): the
  **#11355 GLM CUDA request-starts work** rides (`--learn-conversations`,
  kept-state cut digests through disk images, disk snapshots at any
  admitted position) — our kept-states territory; the
  **TF_KV_COMPRESS_LOSSLESS default flipped ON -> OFF** (opt-in now —
  the v149val battery measures the store-page effect on the 6 GiB
  adoption); the NemoChonk SM12.1 EXL3 runtime lands natively on our
  sm_121 (#11352); the auth-loopback refactor (-97 lines) keeps the
  `--api-key-file` flag intact (verified at the tag). The three
  round-141-cont-50 headline expectations were absent a SIXTH time
  (the withdrawal stands). The rebase: compose-v149 (857 files
  auto-merged, 4 conflicts theirs-primary — the #7868 head-aware
  state plumbing), the round-trip GREEN first try (the 001/003
  regens, the flat desk-context recipe held).

## v1.4.8 released (2026-12-21) — the release check

- **v1.4.8** (`f72ae86d4`, 2026-12-21 22:45, **461 commits** since
  v1.4.7 — the largest delta since v1.4.5): the EXL3 MoE L2 eviction
  hints (#11121) land upstream-native on our decode path (the
  PERF_PLAN front (a) — our #8050 fork-side candidate retires if the
  battery holds); the bit-exact lossless KV compression, the pure-Zig
  bench CLI, the RoCE endpoint persistence, the pruned-GLM MoE support.
  **The auth module changed for the first time since v1.4.5**
  (loopback_auth + an AEAD prefill/decode handover) — the
  `--api-key-file` flag and the non-loopback bind policy survive at
  the tag (verified). The three round-141-cont-50 headline
  expectations were absent a FIFTH time (the withdrawal stands). The
  rebase: compose-v148 (1,091 files auto-merged, 6 conflicts
  fork-primary/union), the round-trip GREEN first try (the 001/003
  regens), the desk gate caught the STALE-STAGING class (the first
  build applied image/patches/ pre-rebase members against the new
  tree — the flat-context recipe restaged, the lesson recorded).

## v1.4.6 and v1.4.7 released (2026-12-18/19) — the release checks

- **v1.4.6** (`f9e247adf`, 2026-12-18): qualified on the FIRST window
  (the v146val campaign-20261218-234652 rc=0) — the compose merged
  1,300 files clean with ZERO conflicts, the round-trip GREEN first
  try, the desk-gate build GREEN first try; the witness identical
  (the twenty-third consecutive), the §2 gates all pass, hardmode
  94 ×2, the vision 4/4, the hostcache value carried. The cheapest
  fold of the arc.
- **v1.4.7** (`beb7f1f4e`, 2026-12-19 23:14, 384 commits/93 changelog
  entries since v1.4.6): qualified on the FIRST window (the v147val
  campaign-20261219-235655 rc=0) — the multi-fill CUDA support
  (#10317) rides; the witness identical (the twenty-fourth
  consecutive), the §2 gates all pass, hardmode 94 ×2, the vision
  4/4, the hostcache value carried. The three round-141-cont-50
  headline expectations were absent from the release notes a FOURTH
  time (the withdrawal stands). The flip LANDED round 203 —
  production serves v1.4.7 live; the bump arc is closed through
  v1.4.7.

## v1.4.5 released (2026-12-17) — the release check + the store-territory desk-read

**The release**: TensorFold v1.4.5 (`c922e1398`, cut from `52cfdec77ec`),
published 2026-12-17 16:17 — one day and ~35 min after v1.4.4. The notes
claim **5,051 commits / 1,244 PRs** since v1.4.4; "Upgrade Requirements —
None. Existing configurations, checkpoints, and API clients upgrade in
place." Every default path claimed 100% bit-exact.

**The three round-141-cont-50 headline expectations: WITHDRAWN — none is
v1.4.5's** (the read-verified disposition):
- **#2843 (the EXL3 grouped-experts decode-grid fix)**: real, shipped in
  the **1.2.9** era ("decode no longer launches three quarters of its grid
  empty"; `experts.zig` re-pinned for it in #3011). Long since folded into
  main — our line has served its substance since the v1.2.x promotions.
- **#2856 (the batched shared MTP drafts)**: real, shipped in **1.4.1**
  ("shared rounds batch MTP drafts across streams while retaining each
  stream's sampling rule"). Already in our v1.4.2+ bases.
- **#3064 (paged FP8 KV)**: **does not exist anywhere in the 9,869-line
  CHANGELOG or the notes**. The closest named items are inkling2's and
  Flash Next's opt-in FP8-KV contracts — neither GLM, neither our mode.
  (Our fp8 KV × `TF_KV_PAGES` marriage remains the #6250 mainline path,
  upstream-native since the round-133 marriage.)

**What v1.4.5 actually carries** (the notes' own sections): the
DeepSeek-V4.1 Metal release support + the 96 GB Mac readiness; the
"Exactness-First Performance, Caching & Self-Tuning Core"; the NVMe KV
brain / CoW prefix tree / KV transfer lease contracts; the speculative
tree + ranked grammar verification; the CLI live subcommand dispatch
(run/setup/doctor/estimate/top); the loopback-vs-network auth policy
with `--require-api-key`; the **unbounded core stream concurrency**
(`--parallel 0|auto|unlimited` — replaces the hardcoded small-stream
ceilings in core CLI, auto-fit, KV pool ownership, lane admission).

**For OUR line (the GLM CUDA serving path)**: one fix and the rest
beside-us work:
- **The GLM CUDA warm-turn handling fix (#6628)** — the warm-turn
  snapshot/cache reuse fix with host-snapshot regression coverage. Our
  multi-turn territory; rides the engine default.
- GLM Metal items (the vision head packing, the TFQ template
  consolidation, the F32 activations) — Metal, not our CUDA line.
- DeepSeek-V4.1 / Qwen4 / FlashNext CUDA kernels — other families.
- The desk-read of the store territory: the delta touches 165
  GLM/CUDA/server files (+12.5k/−0.9k of the +232k total), and only
  THREE files our store members own — `cuda_engine.zig` (1 line: the
  drain refactor `cuda.completion.drain(...)` replacing the bare
  synchronize in `deinit`), `cuda_native.zig` (the shard import
  removal + the `warm_quiet`/`warm_usable` constants — the #6628
  warm-turn fix's wiring), `config.zig` (the JSON-validation refactor:
  `u32Field`/`optInt` bounds-checking replaces the bare int casts —
  the 017-topk4b member's territory). The overlap is small and
  mechanical; the three-way fold is staged (the compose-v145).

**The staging decision (the bump protocol, the round-141 cont. 50
shape)**: the release is out — rebase. The compose-v145 folds the
v1.4.5 delta onto the compose-v144 final (the same three-way method:
A = the compose-v144 state, B = v1.4.4 pristine, C = v1.4.5 pristine;
799 files merged clean on the v144 fold yesterday), the round-trip
against pristine `c922e1398`, the desk-gate build, the v145val battery
(the §2 gates + hardmode ≥ 94 + the vision suite + the hostcache value
re-check + the two new-behavior watches: the auth policy vs our rank
traffic and the `--parallel` replacement vs our serve line's memory
arithmetic). The window launches last.

### The post-v1.4.10 option scan (round 215, 2026-12-25) — the perf
### pull-in inventory, two read-only scans + the desk verification

Scanned: the v1.4.10 environment docs (952 lines), main-since-tag
(70 patches), 153 open PRs, 32 open GLM issues, the checkpoint
ecosystem (HF), the community recipes (sfxnz V6-m4, Mia 1104/1210,
Bizuayeu BIZ, jayleaton W20, the Tobiasris vLLM A/B), and the
platform layer (DGX OS/R580, CUDA 13.3). Desk-verified against the
composed tree: every headline flag below is consumed in real engine
paths (not dead usage-text registrations) and defaults OFF in our
byte-identical engine.

**Already in hand (do not re-recommend)**: `TF_KV_SHARE=16` (the
round-133 store marriage), `TF_KV_PAGES=on` (the fp8-KV marriage),
ABSORB_MMA (store member 001), `TF_GLM_INDEX_CUDA=1`, `TF_GLM_PDL`/
`TF_GLM_MULTI_FILL`/`TF_GLM_SHARED`/`TF_GLM_DSEL`/`TF_GLM_DSCORES`/
`TF_GLM_PROMPT_STEPS`/`TF_GLM_KEPT_SLOT`/`TF_GLM_INDEX_SPLIT=2048`
(all v1.4.10 defaults ON for our shape). The NVFP4-only levers
(PAIR_EXPERTS, WIDE_EXPERT_TILE, TFQ3_GROUPED_MOE) stay N/A by
construction (the round-160 receipt: `m.exl3 != null` refuses them).

**The option list (the value case + the cost)**: see the round-215
sitting's summary; the stage briefs precede any window. The
knobs-qual battery is the standing instrument for the env-flip
tier; the checkpoint/port tier needs its own briefs.
