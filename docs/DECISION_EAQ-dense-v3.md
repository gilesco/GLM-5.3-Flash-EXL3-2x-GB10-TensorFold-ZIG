# DECISION BRIEF — the EAQ Dense v3 line (the recipe scan's one real find)

**For the user's decision. No window is staged; nothing runs until you
pick.**

> **DECIDED (the (user), 2026-12-10): MEASURE-ONLY** — stage the
> checkpoint + the PR compose on the TESTING line only, run the
> battery, read the deltas; the promotion decision comes after with
> our receipts on our shape. The staging brief:
> docs/STAGE_BRIEF_denseval.md. Desk-check additions since the
> brief was written: the PR (#6249) carries its upstream review
> fixes (the two Synthena BLOCKERs addressed; the branch tip
> `60de287a`, 2026-12-07) and is bit-inert when unset; the pack is
> `BobAIDigger/GLM-5.3-Flash-Dense-EXL3-K6-TensorFold` (MIT, 6.26
> GiB — a DENSE ADD-ON over our standing TR3-4bpw reshard, not a
> full checkpoint swap); the memory trade is IN OUR FAVOR (~11.1
> GiB/rank freed vs BF16 dense → the pool GROWS ~22 GiB across
> TP=2).

## What it is

A sibling repo's (Alexbob0's) sequential-calibration dense-projection
quantizer: all **119 ungrouped dense projections at 8 bpw**, 197
grouped experts at 6, calibrated on 327,680 real tokens — upstreamed
as **ashhart/TensorFold PR #6249 (OPEN)**. Shipped as the checkpoint
`BobAIDigger/GLM-5.3-Flash-Dense-EXL3-K6-TensorFold` + a reproducible
exllamav3 quantizer script.

Their own protocol numbers (their receipt, not ours):
- BF16-parity NLL 1.50665 vs Q8's 1.50609 (0.12σ)
- HumanEval 96.0% on 860 samples
- their quality.py 0.74507 BEATS their own Q8 reference

## The engine gap (the desk-check fact)

Our engine has **no EXL3-dense-projection loader** — the DSV41
dense-EXL3 work never went GLM. Adopting the checkpoint class needs
the loader (PR #6249), not just the checkpoint: a store-member-class
adoption (a new patch member composing the PR onto the pin), or a
bump-wait for the PR to mainline.

## The value-if-yes

- A quality lever on the dense projections that the whole
  depth-ladder instrument would read — the hardmode bar (94, the
  standing ceiling) is the primary witness; the needle grid and the
  depth ladder re-run with it.
- A checkpoint change ALSO moves the deterministic probes: the greedy
  witness `80cc3802…` WILL move (this is legitimate — the class of
  checkpoint swaps, like the round-132 TR3-4bpw default swap, re-cuts
  the witness). The gates re-ground on the new bits; the battery
  proves coherence, not bit-parity.

## The costs and risks (named)

- **Memory**: +dense-side bytes (8 bpw dense vs our 4) — the
  admission arithmetic must be re-checked at the 524,288 window × 4
  streams; the pool at 4100 pages is the current whole.
- **Decode speed**: ~3.5% on their own protocol read — the value
  bracket must price it against the quality gain.
- **The quantizer**: our pack is Mia's TR3-4bpw, resharded; theirs is
  a different pack built by their script — serving THEIR checkpoint
  changes the checkpoint, not just the engine.
- **Upstream state**: PR #6249 is OPEN — adopting before it merges
  means carrying a new store member through every future rebase; the
  v1.4.2 rebase just SHRANK the store's surface (the fp8-pages
  marriage upstream-native). Weigh against that.
- **Non-commercial risk**: none recorded — their repo carries no
  NC clause on the checkpoint (verify the HF card's own terms before
  adopting; the DFlash2 drafter's CC BY-NC-ND terms already bind the
  serve).

## The decision options

1. **WAIT for #6249 to mainline** (the zero-maintenance path): the
   release watch flags it on a bump; the adoption then rides a normal
   bump window with the checkpoint swap and a full battery. Cost: the
   quality gain waits upstream's merge cadence.
2. **ADOPT NOW as a store member**: port the PR onto the v1.4.2 pin,
   stage the K6 checkpoint, run the full battery (§2 + hardmode +
   needle + depth ladder + the value bracket) on the testing port.
   Cost: the store grows by one member and the rebase surface grows
   back; the receipt is ours either way.
3. **MEASURE-ONLY first** (the desk's recommendation): stage the
   checkpoint + the PR compose on the TESTING line only, run the
   battery, and read the quality delta against the decode cost — the
   promotion decision then has OUR receipts on OUR shape, not their
   protocol's. The witness re-cuts and the anchors re-ground only if
   promoted.

## The kill criteria (any option)

- The §2 gates do not ALL PASS on the new bits: kill.
- Hardmode drops below the standing bar without a compensating
  quality read elsewhere: kill.
- The admission arithmetic refuses the dense-side memory at the
  524,288 × 4 window: kill (the engine's refusal is a receipt).

## The closest prior instrument

The round-132 checkpoint swap (the TR3-4bpw default adoption): the
4bpw sweep's scorecards, the hardmode bar as the quality witness, the
(user) promotion decision after the sweep — the same shape, at a
bigger instrument set.
