# STAGE BRIEF — qkvbatch (the mul1 qkv batch-size lift: 128 → 512)

## The question

The mul1 qkv projection (the projections stage, 134 ms/pass = the
attention group's biggest single block) processes prompt rows in
**128-row batches** — `exl3.Linear.matmul` refuses m > 128
(`error.Exl3Shape`), so `mul1.Runtime.run` loops 16 times per layer at
m=2,048 with a `cuMemcpy2D` copy-in AND copy-out per batch (32 extra
memcpys/layer when the row stride isn't the natural one). Does lifting
the kernel's row cap to 512 (wider tiles, batched loop) cut the
projections stage measurably — and does the same lift apply to the
output_projection stage (185 ms/pass, the same 128-row contract)?

## The mechanism, desk-read

- `exl3.Linear.matmul` (zig/src/cuda/exl3.zig:231): `if (m < 1 or
  m > 128) return error.Exl3Shape` — the row cap is the kernel's
  tile contract (128-row × n-wide tiles; `pick(w, m, ...)` selects
  the variant by m).
- `mul1.Runtime.run` (cuda_mul1.zig:56): `while (start < rows) :
  (start += 128)` — the loop AND the per-batch 2D copies exist only
  because of the cap.
- The projections stage's arithmetic: 134 ms/pass ÷ 46 layers ≈ 2.9
  ms/layer for a ~0.4 GFLOP GEMM chain — the kernel itself is
  presumably fine; the suspect is the 16× launch + 16× copy-in +
  16× copy-out serial chain per layer.
- The same contract gates `output_projection` (185 ms/pass — the
  fill legs' matmuls run through the same Linear.matmul at ≤128 rows
  per call).

## The patch shape — AS BUILT (026-qkvbatch, the desk audits done)

The desk reads shrank the patch from the feared kernel rewrite to
**admission-policy lifts only** — the kernels are already row-general:

1. `Linear.matmul`'s gate: m > 128 → m > 512 (the admission policy;
   the kernels loop passes internally for any M).
2. `counterBytesFor(w, m)` added: the counter buffer is indexed by
   pass (m rows → ceil(m/16) passes) — the fixed 8-pass form
   (8 × n/128 × 4) would overflow at m > 128. Sized at the cap in
   `Dense.reserve` and the mul1 Runtime's fit checks.
3. `mul1.Runtime.run`: the loop step 128 → 512 (the qkv path — the
   projections stage).
4. `Dense.blocks`: the same lift (the fills/prompt path — the
   output_projection stage), the loop step + the m-aware sizing.

The routing at m in (128, 512]: `wcPick` returns null (its band
ends at 128), `pick` falls to the mid-M P=2 variant — row-general,
the same bits. `sharedBytes` caps at 8 rows/warp regardless. The
PDL trigger fires once (m0 == 0) — the handoff semantics unchanged.

## The value-if-yes

The projections stage (134 ms/pass) and output_projection (185
ms/pass) are ~27% of the main-stream wall combined; halving their
serial-copy overhead is ~80-120 ms/pass of prefill — a user-visible
TTFT move at long prompts (the d12288 cell, ~12K tokens: ~1/6 of the
wall is these two stages).

## The cost

- A member patch on the exl3 linear kernel files + the mul1 runner.
  The kernel change touches the EXL3 codebook's inner loop — the
  bit-safety risk is REAL (the mma chain's row indexing changes).
- One window: the §2 gates + hardmode + the vision battery + the
  bench matrix with the d12288 prefill cell (the chunk4096 probe's
  form rides: c4probe is already in the phase library).

## The bit-safety note

The row-index arithmetic must produce the same sums in the same
order — the mma chain's K-order is untouched (only the row
dimension widens), so the bits SHOULD hold; the greedy witness gate
(80cc3802…) decides, and a moved sha is the void signal, not a
judgment call.

## The kill criterion

- The greedy witness moves on any arm → void, the member dies.
- The projections/output_projection stages don't move beyond the
  bench band while the witness holds → the member records its flat
  and dies (a bit-safe no-change is worthless).

## The alternatives rejected

- The attention kernels themselves (kda 111 + mla 115): the shapes
  are the dense-path matmuls' own; no desk-visible inefficiency.
- The multi-row top-k select (the round-218-cont #1): the stage
  rows measured the select at ~13 ms/pass — the sections' "router
  693" was the mixed accounting; the prize was misread. Dead.
- The expert path: already the grouped one-call form (002-exl3prompt);
  the chunk lever measured NO (round 220).

## The closest prior instrument

The chunk4096 battery (the round-220 A/B): the same arm form
(timed-restart arms + the boot-line witnesses + the c4probe value
cells), now with the §2 quality gates ADDED (a member patch demands
the full battery, not the bench-only knob form).

## THE VERDICT (round 222, campaign-20261227-191435, rc=0)

**QUALIFIED AS A NO.** The kill criterion fired: bit-safe (the
witness `80cc3802…` held; g1–g4 PASS) but no value beyond noise —
d12288 11.4 → 11.3 s (−0.9%), d4096/d0 tied, the bench pp cells
−0.3..−0.6% (downward). The 026 member dies: it stays out of the
default PATCHES, the store keeps the file on disk (the retired
members are never deleted), the question closes.

**The post-mortem**: the projections stage is COMPUTE-FLOOR — the
mul1 GEMM chain at m=2048/d=1536 costs what the fp32-FMA
arithmetic says, and the 128-row copies were already hidden behind
the compute (async issue + PDL overlap). A stage at its compute
floor cannot be moved by re-batching its launches — only by a
faster kernel or a smaller problem.
