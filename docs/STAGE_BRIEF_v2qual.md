# Stage brief: v2qual — the Mia v2-4bpw mul1 checkpoint arm

## The question

The Mia-AiLab **GLM-5.3-Flash-EXL3-v2-4bpw** checkpoint (the `mul1`
codebook + native 5/6-bit mul1 dense/attention/lm_head) measured at
2× RTX PRO 6000: **prefill 2,900–3,008 tok/s at TP=2 (~2× our
1,500–1,600)**, decode 57.7/96.0 (×1/×4), PPL −0.04% vs BF16, code/
tools KL 0.0124 — better fidelity than both our TR3 pack and Mia's
stock 4bpw. Does it beat our standing pack on OUR engine, OUR
gates, OUR clocks — and by how much on the cells that matter?

## The value-if-yes

- A ~2× prefill move is the largest measured delta available in
  our exact shape — the user-visible number is time-to-first-token
  on every long prompt and the giant-window fill (the 524K prefill
  wall).
- The fidelity claims (PPL −0.04%, the code/tools KL) if they hold
  on our §2 gates + hardmode would make the switch strictly better
  on both axes.
- The negative case is also valuable: the mul1 codebook's
  dual-path dispatch is Mia-1210-patch territory (their engine
  patches, not ours) — if the pack underperforms on OUR store,
  the receipt names which side owns the gap (the checkpoint vs
  the kernel path).

## The instruments (the constants measured before)

- The A/B: the v2 pack vs our standing TR3-4bpw-reshard, the SAME
  battery (the §2 gates + hardmode ×2 + the bench matrix), the
  same window. The order-matched comparison is the standing
  anchors.
- The pack swap: the model-id flip in the window's serve (the
  checkpoint path is a config value; no patch change — the store
  rides unchanged).
- The desk check FIRST: does our v1.4.10 + the 18-member store
  LOAD the mul1 codebook at all? The mul1 codebook landed
  upstream in the 1.2.x era (#11305's bucket form), but the v2
  pack's native 5/6-bit mul1 dense/attention/lm_head is NEWER
  than our pack's format. A load refusal is a RECEIPT (the
  admission prints its own arithmetic) — the brief treats a
  clean refusal as the answer for the dense-side claim.
- The download: ~150 GiB into the HF cache on the head
  (721 GiB free — room exists; the download rides this sitting's
  tail, not the window).

## The safety legs

- The witness `80cc3802…` — a CHECKPOINT change legitimately moves
  the greedy sha (the standing rule says so: "a legitimate
  checkpoint/patch change legitimately moves the sha; the warning
  names which"). The §2 gates' CONTENT equality (g1–g5) is the
  real gate; the witness becomes the cross-pack sanity probe, not
  an identity gate. The receipt records the new sha and the
  cross-pack g1 comparison.
- Hardmode ×2 ≥ 94 on the new pack; the vision suite 4/4.
- The bench matrix + the hostcache value: the pack must not lose
  the giant-resume value.

## The kill criterion

- The §-gate miss or hardmode < 94 kills the candidacy (quality
  first, always).
- A load refusal on the mul1 format kills the arm cleanly (the
  receipt carries the admission's arithmetic).

## The cost

One window (~50 min) after the ~150 GiB download. The A/B arms run
in ONE window (the same serve, the pack swapped between arms — the
arm-distinctness duty: the pack id is the distinguishing input).

## THE DESK CHECK'S ANSWER (2026-12-27, before any window)

The brief's load-format check returned a CLEAN REFUSAL: the v2
pack's `codebook: mul1` is refused BY NAME at admission
(`exl3.mul1_refusal` — "MTP and vision projections are not loaded
by the CUDA family"); the refusal triggers on the codebook name
alone, before any weight is read. Mia's dual-path mul1 dispatch is
their fork-only engine work (the 1210 recipe's 96 patches) — never
ported upstream. **The B1 arm is BLOCKED on porting it** (a heavy
port on the heaviest recent fold — not this sitting's cost).

## THE PIVOT: packval — the B4 arm measures now

The B4 arm (Mia-AiLab **GLM-5.3-Flash-EXL3-4bpw-TensorFold**, the
stock mcg pack — lower KL than TR3 on all six sets, GSM8K +0.8pt)
loads clean and is ALREADY ON THE HEAD'S DISK. The packval phase
(the graphsqual clone) measures it against the standing TR3 pack:
one window, the Mia pack arm with the full quality leg (the §2
gates + hardmode ×2 + the hostcache value), the witness becoming a
CROSS-PACK SANITY PROBE (a checkpoint change legitimately moves the
sha — the §2 CONTENT gates are the real comparison; the receipt
records the new sha beside the standing one).

The adoption bar: hardmode ≥ 94 on the Mia pack + every § gate
PASS + the value carried. The flip-style decision after.

## THE DESK SCOPING REVERSAL (round 222 cont., 2026-12-27): THE BLOCK
## IS NOT THE 96-PATCH PORT — IT IS ONE ADMISSION GATE

The user's value-flow review prompted a re-scope of the B1 block.
The facts from the pack on disk (the v2-4bpw snapshot d07468e7) +
the v1.5.0 tree:

1. **The pack has ZERO MTP tensors** (the weight index: no
   mtp/nextn/draft names at all) — the refusal's "MTP projections"
   worry does not exist in THIS pack.
2. **The vision tower is NOT mul1-quantized** (347 visual tensors,
   all plain bf16 in the safetensors, absent from the pack's
   tensor_storage map entirely).
3. **The CUDA kernels ALREADY carry the full mul1 variant ladder**
   (exl3.zig's variant table: the half-steps 3..13 = 1.5–6.5 bits;
   the lin2 group form is mul1-specific and already ported). The
   language model's 36,288 layer modules are all mul1 at 4.02
   avg bits — arithmetic our kernels read.
4. **The `admit()` refusal fires on the codebook NAME alone**
   (cuda_exl3.zig:59) before any width is read.

**The revised block**: the port is an admission lift + a loader
verify (the mul1 TensorFold pack's own shard/pack form must map to
our loader's expectations), NOT the fork's 96-patch dual-path
dispatch. The dual-path mul1 dispatch machinery the fork built
appears to be their HOST-side implementation of the same format —
ours already reads it.

**The next desk step before any window**: a `--check`-style load of
the pack on the testing serve with the gate lifted (a one-line
member patch: admit() reads the mul1 codebook's widths instead of
refusing). A clean load + the bit-witness comparison against TR3
answers whether the format is byte-compatible; the value battery
then measures the claimed ~2× prefill against the standing pack.
