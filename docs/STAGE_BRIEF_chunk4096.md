# STAGE BRIEF — chunk4096 (the chunk-doubling lever)

## The question

Does doubling the compiled prompt-chunk size (`prefill_rows` 2048 → 4096)
deliver a measured prefill gain on this line, at no admission cost?

## The value-if-yes

The d12288 prefill wall (~12.3K tokens = **6 chunks on arm A / 3 on arm
B** — the cell the A/B actually sees; the first design's d4096 cell was
ONE chunk on both arms, 2035 < 2048, and could not see the lever) moves
visibly faster than arm A's. If the Mia-1104 receipt's +7% shape holds,
our large-prompt fill (~160 s for 250K) drops to ~148–150 s — a
user-visible prefill number on every long upload.

**The null-cell check**: d4096 (~2,035 tokens = one chunk either way)
must tie across arms; a gap there means something besides the chunk
size moved.

## The cost

- Arm B re-prepares: the PATCHES change is fingerprinted, and the
  Dockerfile stages `COPY patches/` BEFORE the compile layer — arm B pays
  a full engine recompile (the image tag is TF_REF-keyed, so the rebuild
  is unavoidable). This is the window's dominant wall-clock cost.
- +232 MiB to +1.4 GiB/rank of rows-scaled scratch (desk-derived; the
  logits buffer's allocation policy decides which end). Against the
  live 5.8 GiB free room: "enough for 4" must hold — the phase DIES if
  arm B's own boot line reports less.

## The instruments

- **The arm witness**: the engine's own boot line ("prompts in passes of
  up to N rows") — A must say 2048, B must say 4096. The arm's
  distinguishing input is the 025 member's presence in the PATCHES list;
  the witness verifies it reached the binary.
- **The value number**: the d12288 wall (the multi-chunk cell) plus the
  d4096 null-cell anchor and the d0 sanity anchor, single-shot per arm
  via `c4probe` (rides `chat()` so the auth wrapper applies — the
  round-218 lesson).
- **The clean anatomy**: the prompt-trace stage rows (the round-218 cont
  instrument — the sections' router bucket is mixed; the trace rows are
  the clean per-stage split), captured per arm from the container log.
- The d0 probe is the decode/small-prefill sanity anchor, not the value.

## The closest prior instrument

The prefillprof window (campaign-20261227-135015, round 218): the same
prof/trace capture shape, same FILL_WORDS seed family, same chat()
probing. This A/B diff adds the arm split (PATCHES lists) and the
per-arm boot-line witnesses; the anatomy half is inherited nearly
verbatim — its stage-row extraction is what round 218 cont. digested.

## The arms

- **A**: the standing 9-member store (config.sh's PATCHES), 2048 rows.
- **B**: the same 9 + `025-chunk4096.patch` (one line: the constant),
  4096 rows. Round-trip verified: the full 10-member stack replays
  byte-exact onto v1.5.0 (the rt receipt on the compose desk).

## The bit-safety note

The chunk size changes a cold pass's CUT POINTS; the §2 gates
(g3's resumed=fresh) are the gate if the arm qualifies, and the witness
may move legitimately. The flip decision is the user's, per the
round-141-cont-50 policy.

## The kill criterion

- Arm B's boot line doesn't say 4096 (the member didn't reach the
  binary), or the admission gate fires (fewer than 4 windows), or the
  d12288 wall ties or regresses while d4096 ties (the null cell holds —
  the lever does nothing visible) — the arm voids and the lever records
  its no in the ledger.

## The void chain this launch must not repeat (2026-12-27)

Three windows voided staging this phase; each fix is desk-verified in
the phase text now:

1. **rc=127 in 4 s**: the out-of-quote backslash-newline in the patch
   list ended the assignment and bash executed the second quoted word
   as a command → the in-quote continuation form.
2. **rc=1 after arm A loaded (20 min spent)**: `local d="$1"
   req=...-$d-...` — `local` expands all args before assigning → split
   statements.
3. **rc=1 after arm A fully measured**: the anatomy capture grepped an
   empty log under pipefail (the restart env omitted `TF_GLM_PROF=1`,
   so the prompt trace never armed) → the prof knob added + `|| true`
   on the WF sum. AND the same void exposed the value-cell blindness:
   d4096 is one chunk on both arms; d12288 (6 vs 3 chunks) is the cell
   that sees the lever.

## Alternatives rejected

- The multi-row top-k select extension (lever 1): the bigger prize but
  engine kernel work; staged AFTER this cheap receipt-backed lever.
- The Mia-pack `MODEL_ID` flip: a different checkpoint, not this
  lever's question.
- Measuring via the d0 cell only: the d0 prefill is ~5 tokens — no
  chunk-boundary effects survive; d4096 is the honest cell.
