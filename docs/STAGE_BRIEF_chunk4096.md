# STAGE BRIEF — chunk4096 (the chunk-doubling lever)

## The question

Does doubling the compiled prompt-chunk size (`prefill_rows` 2048 → 4096)
deliver a measured prefill gain on this line, at no admission cost?

## The value-if-yes

The d4096 prefill wall (a 4,096-token prompt's fill+draw) moves visibly
faster than arm A's; if the Mia-1104 receipt's +7% shape holds, our
large-prompt fill (~160 s for 250K) drops to ~148–150 s — a user-visible
prefill number on every long upload.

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
- **The value number**: the d4096 wall (one fresh 4,096-token prefill +
  256-token draw), single-shot per arm via `c4probe` (rides `chat()` so
  the auth wrapper applies — the round-218 lesson).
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
  d4096 wall ties or regresses — the arm voids and the lever records
  its no in the ledger.

## Alternatives rejected

- The multi-row top-k select extension (lever 1): the bigger prize but
  engine kernel work; staged AFTER this cheap receipt-backed lever.
- The Mia-pack `MODEL_ID` flip: a different checkpoint, not this
  lever's question.
- Measuring via the d0 cell only: the d0 prefill is ~5 tokens — no
  chunk-boundary effects survive; d4096 is the honest cell.
