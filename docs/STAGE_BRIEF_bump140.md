# The stage brief — the sixteenth bump: v1.3.10 → v1.4.0

## The question

Does v1.4.0 (`ebc4d296e`, 2,157 commits past our v1.3.10 pin) + the
re-anchored 17-member store serve the promoted config bit-exactly —
with the breaking rank-identity migration done — and what does the
minor release carry for our line?

## The value-if-yes

- The line stays current through the 1.4 minor gate; the alias
  retirement proves the bump protocol survives upstream's breaking
  changes, not just its additive ones.
- The new levers land beside the ones v1.3.10 brought:
  `TF_GLM_KV_SPLIT=1` (#3676 — per-class KV admission), 
  `TF_GLM_PRICED_WINDOWS=1` (#4573 — the verify windows priced from
  measured startup timings instead of seed formulas — DFlash2's
  drafted-row count becomes cost-based), the `mul1` EXL3 expert
  loader (the second quantization family), `TF_CUDA_HOST_WFE=1`
  (the aarch64 two-rank RoCE proxy wait — our exact hardware path).
- The prompt-cache spill/restore pinning (#89-line) touches our
  resume family.

## The breaking change (proven live on the release archive, this desk)

**`TF_GLM_WORLD`/`TF_GLM_RANK` are REFUSED at the open on 1.4.0+**
(`TF_GLM_WORLD was replaced by --tp in 1.4.0; launch with --tp`) —
the boot warning's "until 1.4.0" deadline has fired. The engine's
own `retired()` check compares the release against
`alias_retire = "1.4.0"` and refuses. **The migration is done in
this sitting**: `--tp $TP` rides the shared serve args, `--rank N`
joins each rank's own command tail; the alias env names are gone
from start.sh (both command branches per rank; zero alias env left).

## The release content for our line (the 335-entry changelog read)

- `TF_GLM_KV_SPLIT=1` (#3676) — the KV owner classes; opt-in.
- `TF_GLM_PRICED_WINDOWS=1` (#4573) — the DFlash2 verify windows
  priced from measured timings; outputs unchanged; opt-in.
- The `mul1` EXL3 expert loader — an all-mul1 checkpoint refuses
  with a reason; our mcg checkpoint loads as before.
- `TF_CUDA_HOST_WFE=1` (#65-line) — the aarch64 RoCE proxy wait;
  opt-in; our two-GB10 RoCE path.
- The dense-MLP bf16 loader fix (#3680) — not our checkpoint.
- The compose unions: the fp8-pages marriage re-threaded through
  upstream's kv-split rework (the Paged/State layout grew the
  classes/ltable fields beside our kv8/ls fields); the Forward init
  gained `.bi` and `.mul1` beside our `.absorb_mma`/`.moe_fuse`.

## The staging state (this sitting)

- The compose: the composed v1.3.10 ground rebuilt (pristine
  45aae07b + the active 17 = `3412458f9`), v1.4.0 merged — 17
  conflict regions in 9 files resolved (the registry of unions in
  the compose commit).
- The store re-gen: five members re-cut (001, 002, 003 — the fp8
  marriage re-threaded — 010, 012), the rest verbatim/markers.
  **The round-trip gate GREEN: pristine v1.4.0 + the store = the
  composed tree, 0 diffs.**
- The pin flipped (ebc4d296e, 40 chars); the start.sh migration
  landed; the fingerprint moves the prepare.
- The battery: `v140val` (the v1310val shape re-dated).

## The kill criteria

- ANY gate FAIL → the pin holds at v1.3.10; the receipt names the gate.
- The witness DIFFERENT → the pin holds; the bisect protocol arms
  before any second window.
- The serve refuses at the open (a rank-identity gap the migration
  missed) → the receipt carries the refusal verbatim; the migration
  is repaired before any second window.

## The closest prior instrument

The v1310val battery (campaign-20261205-014102): the same §2 gates +
hardmode + vision + walls + the value bracket. The diff: the engine
is 2,157 commits ahead through a minor-version gate, the rank
identity rides flags now, and the hardmode frame stays v3.2.0.
