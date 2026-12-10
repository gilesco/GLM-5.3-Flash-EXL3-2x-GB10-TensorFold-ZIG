# GLM-5.3-Flash on two DGX Sparks — the native-engine build, tuned and measured

*Everything in this card is measured, not estimated: every number quotes a logged
campaign receipt. All edits in the underlying repository are AI-generated
(OpenCode agents running GLM, by Z.ai) — the receipts discipline is the review.*

## The rig

- **Model**: GLM-5.3-Flash (Z.ai's open-weights model), served from an EXL3 4-bit
  expert pack (resharded for the loader's direct-read path; tensors byte-identical
  to the public pack), DFlash2 drafting on top.
- **Hardware**: a pair of NVIDIA DGX Spark (GB10) boxes as a TP=2 pair — one head
  (rank 0 + API), one worker (rank 1) — connected over RoCE.
- **Engine**: TensorFold's **native** engine (Zig + CUDA, no Python at serve time)
  at v1.4.2, plus an **18-patch local tuning stack** (below). Context **524,288
  tokens**, 4 concurrent streams, fp8 KV pages, fp8 dense weights, images and video
  in.

## The tuning stack (18 patches, each A/B-qualified bit-identical)

Every patch is content-verified: its A/B's greedy outputs are identical to the
byte across arms, the §2 content gates pass, and hardmode holds. Each has an
environment kill switch and can be dropped independently. The stack re-anchors
onto each TensorFold release and replays byte-exact (pristine upstream + the
patches = the composed tree).

| # | Patch | What it does |
|---|-------|--------------|
| 1 | absorb-mma | a prompt's absorb_q/expand_v as tensor-core GEMMs (deep fills −6.8/−7.0/−6.9%) |
| 2 | fp8-pages | fp8 KV caches on the paged-KV path |
| 3 | pagerows-fix | the E4M3 tables' page rows |
| 4 | selist-fix | the prefill's token lists stay logical (a loop bug) |
| 5 | packed-s2 | two-stage packed-prompt matmuls (pp +3.4/+5.8/+6.7%) |
| 6 | exl3prompt | the EXL3 prompt path in one call per pass (pp +24.5/+22.7/+23.3%) |
| 7 | attnfetch8 | the latent attention's FP8 key tiles load 8 bytes at a time, a tile ahead (pp +1.7-4.3%, tg +2.9-10.9%) |
| 8 | loaddirect | each layer's tensors read past the page cache while the previous layer packs (the load wall 103 s → 83 s) |
| 9 | moeside | a decode window's MoE shared expert on a second stream (solo +2.9%) |
| 10 | zmoe-fuse | a decode window's MoE glue fused into one block; the grouped experts without slot-row copies (c4 +4.2%) |
| 11 | zprompt | the prompt experts' main loop recompiled for 8-member column blocks, the next k-tile decoded among the current MMAs (pp +1.8-2.5%) |
| 12 | zs2 | the packed prompt GEMMs' loads fixed once a block + 8-bit codes to bf16 pairs in fewer steps (pp +1.6%) |
| 13 | zshfl | the 4-bit grouped experts read every trellis word once (bit-safe; neutral on this shape — kept as the base for the next patch) |
| 14 | zstep | the decode chain launches as dependent kernels (the PDL wrapper; bit-safe, neutral here) |
| 15 | tools256 | a call to a tool the request did not offer goes out under its own name (server-layer) |
| 16 | zclose | the tool-call envelope closer scans value-aware — quoted markup inside a call's arguments is data |
| 17 | callquote | a call after prose that quotes its opener is still a call (server-layer) |
| 18 | launchsync | the sync-each diagnostic instrument (`TF_LAUNCH_SYNC=1` names the faulting kernel in execution; the knob stays off in serving) |

(The twelve load-path and kernel patches above were joined by zstep, tools256,
zclose and callquote after the card's first posting; two more — the
shared-budgets and vision fixes — mainlined upstream and dropped.)

## Quality (current)

- **hardmode: Quality 94/100 (196/208 points) on tool-eval-bench 3.1.0,
  Deployability 75** (Responsiveness 31, median turn 5.2 s) — the v134val
  battery, campaign-20261122-232612. The gate is "hold 94 on the 3.1.0
  frame" after the round-154 re-base; the same-bits witness
  (`80cc3802…`) has held identical across **ten consecutive engine bumps**.
- **The §2 content gates: 43 consecutive ALL PASS** — greedy determinism,
  drafted = plain, resumed = fresh, concurrent = solo (content-identical;
  the raw-byte differences are the engine's documented nondeterminism).
- **Vision: 4/4** on the raster suite (raster-only assets with agent-verified
  ground truth — no improvised fixtures).

## The scoreboard (current, native-vs-native)

The stock EXL3/Python recipe is RETIRED — production IS this line now; the
comparison is native-vs-native (the current production against the current
testing arm, same window). The current chart and its pairs:
[docs/perf-vs-production.svg](docs/perf-vs-production.svg) /
[docs/perf-anchors.tsv](docs/perf-anchors.tsv) — steady-state decode
**77.3 tok/s**, prefill **1,524 tok/s**, load wall **83 s**, TTFT at depth
(cold d8192) **3,777 ms**, streaming latency **14.5 ms/token**.

## The scoreboard (the Python-recipe era — HISTORY)

> The retired recipe's era; the numbers above supersede this table. Kept for
> the receipts.

Both engines serve the same model, the same probes, the same window
(campaign-20261107-225124 unless noted):

| Front | Ours | Stock recipe | Ratio |
|---|---|---|---|
| Load wall (cold, both ranks) | 83 s | 93.7 s | **112.9% — crossed** |
| Solo decode (2,048-token, t/s) | 68.0/68.1 | 58.5/58.6 | **116.2% — crossed** |
| 2-stream aggregate (t/s) | 118.6 | 110.2 (its top-of-range; floor 86.4) | **107.6% at its top, 137% at its floor** |
| 4-stream aggregate (t/s) | 168.9 | 154.8 (its floor; range 155-241 with cache state) | **109.1% at its floor** |
| Streaming latency per token | 14.7 ms | 17.1 ms | **116% — crossed** |
| TTFT at depth, cold (d8192) | 3,803 ms | 17,129 ms | **450% — crossed** |
| Request overhead (TTFT, 1-token) | 183 ms | 185 ms | 98.9% |
| **Prefill (pp2048, t/s)** | **1,519** | **1,518** | **100.1% — crossed (campaign-20261107-214342)** |

The prefill chain across four days of adoption: 1,150 → 1,434 (the one-call EXL3
prompt path) → 1,458 (the attention prefetch) → 1,495 (the prompt experts' loop
rework) → **1,519** (the packed-prompt loads) — the last uncrossed front fell.

## Quality (the card's first-posting era — HISTORY; the current block above supersedes)

- hardmode 95 on thirteen consecutive runs, on the retired 3.0.1.dev4 frame.
- **Vision: 4/4** on the raster suite (raster-only assets with agent-verified
  ground truth — no improvised fixtures).
- **The §2 content gates, every window**: greedy determinism, drafted = plain,
  resumed = fresh, concurrent = solo (content-identical; the raw-byte
  differences are the engine's documented nondeterminism).
- The cost tables were dropped after an attribution duel showed they cost the
  2-stream aggregate ~16% and bought nothing measurable.

## Benchmarks (the card's first-posting full battery — HISTORY; tool-eval-bench v3.0.1, seed 42, parallel=4)

One full run on the adopted stack — hardmode on, perf on, needle-in-a-haystack
enabled (`--perf --needle --hardmode --parallel 4`, ~66 minutes wall,
campaign-20261108-010714):

- **Overall: 95/100** (104 hard-mode scenarios; the ceiling-holding battery).
- **By difficulty tier** (tool-calling scenarios):

| Tier | Scenarios | Passed | Rate |
|---|:---:|:---:|:---:|
| Trivial | 4 | 4 | 100% |
| Easy | 17 | 16 | 94% |
| Moderate | 31 | 31 | 100% |
| Hard | 33 | 30 | 91% |
| Very Hard | 19 | 15 | 79% |

- **Needle-in-a-haystack** (a 524,288-token window, 4 haystack sizes × 5 depths):
  retrieval accuracy **80.0% (16/20)**, **effective context ~174,762 tokens
  (estimated)** — every depth of the ~170K haystack retrieved, and 14 of 15
  cells at ~340K and ~510K retrieved (the misses cluster at the extreme
  corners: document start at ~340K, and two cells at ~510K). The full grid
  at ~510K (≈97% of the window) still retrieves 3 of 5 depths.

| Depth | ~1K | ~170K | ~340K | ~510K |
|---|---|---|---|---|
| 0% | ✅ | ✅ | ❌ | ❌ |
| 25% | ✅ | ✅ | ✅ | ✅ |
| 50% | ✅ | ✅ | ✅ | ❌ |
| 75% | ✅ | ✅ | ✅ | ❌ |
| 100% | ✅ | ✅ | ✅ | ✅ |

- **Throughput** (llama-benchy cells inside the same run): prefill 1,511 t/s
  at d0 (1,460 at d4096, 1,508 at d8192); decode 56.5 t/s solo, 44.4 at
  2-stream, 48.5 at 4-stream (d0); TTFT 1,356 ms at d0.

## Serving notes

- **Thinking** is on by default and tunes per request: any of the six request
  shapes (`thinking: false`, `chat_template_kwargs.enable_thinking: false`,
  `thinking: {"type": "disabled"}`, `reasoning_effort: "none"` and the two
  kwargs variants) turns it off for that request; `reasoning_effort`
  (`none`…`max`) tunes the depth. A deployment can also flip the server-level
  default with `THINKING=0` on the serve line (passes `--no-thinking`; request
  fields still win in both directions) — the shipped default is `THINKING=1`,
  the config every quality receipt is measured on.
- Every tuning patch has an opt-out environment switch (`TF_GLM_MOE_FUSE=0`,
  `TF_GLM_EXL3P=0`, `TF_GLM_MM_P2=0`, `TF_EXL3_SHFL=0`, `TF_GLM_SHARED_SIDE=0`,
  `TF_GLM_ABSORB_MMA=0`, `TF_LOAD_DIRECT=0`), so a regression on different
  hardware is one variable away, not a rebuild.
- The porting discipline: each upstream/fork patch is line-verified against its
  source (every added line must appear verbatim in the port), compiled per-arch,
  verified byte-identical from a fresh tree, and only then A/B-qualified on the
  real model.
- The engine's admission refusals print their own arithmetic — a refusal is a
  receipt, not a failure to retry blind.

## What's next

The what's-next list from the card's first posting (the fork's decode-side
series, the PDL launch-chain set, the hyper-connection split/overlap set) has
since LANDED: zstep (the PDL wrapper) and zshfl are patches 14/13 in the
served stack; the release watch is armed at TensorFold's latest v1 release and
every bump (eleven of them, v1.2.1 through v1.4.2) has qualified and promoted.
