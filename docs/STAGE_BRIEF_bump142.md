# STAGE BRIEF — v1.4.2 bump (the eighteenth): the fp8-pages marriage
# goes UPSTREAM-NATIVE

## The release (read from the tag, not memory)

TensorFold **v1.4.2** (`4781e283`, released 2026-12-09 — today), 573
commits past v1.4.1 (`2ff9f5c33`). The expected headlines from the
watch note did NOT land: #2843's EXL3 grouped-experts decode-grid fix
is NOT in the release; #2856's batched shared MTP is NOT in;
#3064's paged FP8 KV is NOT in (and #3064 stays closed on Ash's
no-lossy-format policy). What DID land is bigger for our line:

**THE MARRIAGE GOES UPSTREAM-NATIVE (#6250, by Alexbob0 — the recipe
scan's closest sibling, landed 2026-12-03, merged 2026-12-09).**
`--kv-cache fp8` on shared KV pages (`TF_KV_PAGES=on`) is now
first-class upstream: the fp8-pages marriage our 003 member composed
by hand from Mia's 0017-0025 (and defended through seventeen bumps
because upstream refused the lossy format) is now the engine's own
code. The other GLM-5.3-Flash CUDA items:

- `TF_GLM_MTP_CHAIN=1` (off by default): native MTP draft IDs stay on
  the GPU between depths; picks download once a round (#5149, every
  output bit unchanged) — a decode lever at TP=2, our shape.
- `TF_GLM_DFLASH2_ONE_SYNC=1` (off by default): removes a redundant
  stream wait before rank 0's result readback; bytes identical — a
  decode lever on OUR DFlash2 line.
- `TF_GLM_COPY_SHARE=1` (off by default): shared rounds' copies ride
  the lone ramp up to each stream's row share; every reply equal to
  its alone run (#3333).
- `TF_GLM_REQUEST_STARTS=1`: a warm pass runs after each reply so the
  next turn resumes past it (#3147, for #3109) — the round-139 cont.
  warm-turns item, UPSTREAM NOW.
- The GB10 NaN fix: the index scores keep NaN from a visible key so
  the kernel contract's nonfinite gates pass on GB10 (#4377).
- `TF_GLM_KV_LIVE_HALF` + `--learn-conversations` now compose (#5436).

## The rebase's design question — desk-check FIRST, before composing

**Is our composed 003-fp8-pages member now REDUNDANT?** Upstream's
implementation is Alexbob0's independent work (their recipe's 0008 +
the PR basis); ours is Mia's 0017-0025 composed. Both carry the same
substance (fp8 E4M3 latent KV on 512-row shared pages) but the code
differs. The desk-diff answers: which file-level deltas our marriage
carries that upstream lacks (the pagerows/selist fixes ride ours —
005/006 were composed INTO the marriage). The compose decision:
- if upstream's #6250 covers the marriage's substance AND the
  pagerows/selist fixes: the store may DROP to ~15 members (003
  retired, 005/006 absorbed upstream) — the round-trip verify proves
  the byte-exactness of whatever compose we land.
- if ours carries deltas upstream lacks: keep 003 composed ON TOP of
  the new base (the marriage survives its eighteenth bump).

## The value-if-yes

- **The bump QUALIFIES** (the witness `80cc3802…` IDENTICAL across the
  eighteenth bump, the §2 gates ALL PASS, hardmode holds on the v3.2.0
  frame, the vision 4/4, the walls in band): the line moves to v1.4.2
  and the fp8-pages marriage is no longer ours to maintain — upstream
  carries it; our rebase surface SHRINKS for every future release.
- The new opt-in decode levers (`MTP_CHAIN`, `DFLASH2_ONE_SYNC`,
  `COPY_SHARE`) are SEPARATE value questions — NOT part of this bump
  (the bump is bit-conservative; the levers get their own A/B briefs
  after the base qualifies).
- A gate FAILS: the bump waits; the release notes record the failure.

## The protocol (the round-141 v1.2.7 shape, verbatim)

1. **The pin**: `local.sh` TF_COMMIT → `4781e2836f6fe6b01ac423480585f
   cad151317` (v1.4.2), on the HEAD's checkout AND the testing line's.
2. **The compose**: the store re-anchored onto v1.4.2 state-machine
   style (the alphabetical staging order; the committed-tree
   round-trip after every regen).
3. **The round-trip verify**: pristine v1.4.2 + the store = the
   composed tree, zero diffs — the all-member cmp on the committed
   tree.
4. **The battery**: `v142val` — the same-bits witness + the §2 gates +
   hardmode on the v3.2.0 frame + the vision 4/4 + the walls + the
   value bracket.
5. **The promotion**: on PASS, production restarted through its own
   scripts; the served version string `1.4.2` verified live; the
   release watch's PIN_TAG → v1.4.2.
6. **The launch last**: one window carries the compose verification
   and the battery.

## The kill criterion

The round-trip verify fails (the store will not compose onto the new
base byte-exact): the compose is NOT forced — the receipt records the
conflict, the members' re-anchoring is designed against the actual
diffs, and the window re-runs. Never a hand-fuzzed patch.

## The cost

One window: the compose verification + the v142val battery (~25 min
of GPU after the build). The build itself compiles on the head (the
docker cache rebuilds for the new commit).
