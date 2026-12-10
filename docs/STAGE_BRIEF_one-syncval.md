# STAGE BRIEF — one-syncval: the TF_GLM_DFLASH2_ONE_SYNC=1 A/B

## The question

Does removing the duplicate stream wait before DFlash2's two readbacks
move the decode/ITL row at our serving profile? The knob ships in our
pinned v1.4.2 (#5414): without it, rank 0's DFlash2 path takes one sync
before EACH of its two readbacks; with `TF_GLM_DFLASH2_ONE_SYNC=1`, one
sync covers both — upstream's claim is **bytes identical** outputs (the
mechanism is a wait-count reduction on the host side, not a math
change). Our serve runs DFlash2 on every decode step (`DRAFTS=1`), so
this is the one v1.4.2 lever that engages on the standing path.

## The value-if-yes

- The ITL row moves (the anchor 14.5 ms/token) or the steady-state
  decode bracket moves beyond the arm spread: a standing-row move on a
  knob that costs nothing but an env var — the decode latency opencode
  feels on every drafted step.
- Flat inside the ±5% order-matched band on both value cells: the
  wait's cost is smaller than the instruments' noise — close without
  adoption, the knob stays unset, and the finding is recorded as
  upstream data (the host-side wait is not measurable at our shape).

## The arm-distinguishing expectation (named up front)

The mechanism touches ONLY the DFlash2 readback path — the greedy
witness (`80cc3802…`) must stay IDENTICAL on all three arms (upstream
claims bytes identical; a moved witness on ANY arm kills the
adoption). The value cells are the steady-state decode bracket
(2048 tokens, wall incl. prefill — the v142val instrument) and the ITL
reading; the prefill/prompt path is untouched by design, so the pp cell
is expected FLAT and does not judge.

## The arms (order-matched, the round-141 keepseqsval shape)

default(1) → `TF_GLM_DFLASH2_ONE_SYNC=1` → default(2), each arm the
steady-state bracket (two 2048-token greedy generations, wall incl.
prefill) + an ITL reading + the greedy witness + the §2 gates (g1–g4
+ the g5 note) on the ON arm. The value cells judge against the
bracketing defaults' mean inside the ±5% order-matched band (the
round-149 drift map).

## The desk-calibrated constants (measured before the window, not in it)

- The greedy witness `80cc3802…` — the standing reference probe's
  content sha, identical across nineteen batteries (the v142val receipt
  campaign-20261210-104542 re-confirmed it on v1.4.2 itself).
- The steady-state bracket's arm spread: 75.9/73.1 tok/s on the
  v142val battery — the arm-to-arm drift the ±5% band must absorb.
- The ITL anchor 14.5 ms/token (the anchors' streaming-latency row).
- The knob's parse surface: `cuda_ranks.zig` reads it on every rank
  (`0 or 1` strictly; anything else refuses at startup — a refusal is
  a receipt, not a failure).

## The safety net

- The §2 exactness gates ALL PASS on the ON arm; the greedy witness
  IDENTICAL on all three arms.
- The vision suite on the ON arm (the DFlash2 path serves the same
  drafted windows with vision rows present).
- The knob is env-only: no patch, no rebase, no image rebuild — the
  arm restart carries it through `env_args()` (the EXPORTED-env
  forwarding path; the round-181 lesson — the container's env is the
  witness, not the config files).

## The kill criteria

- The witness moves on any arm: kill (the bytes-identical claim broken).
- A §2 gate fails on the ON arm: kill.
- Both value cells flat inside the band: close without adoption.

## The closest prior instrument

The v142val value bracket itself (the steady-state bracket instrument,
campaign-20261210-104542) — this A/B re-uses its exact cell shape with
the ON arm carrying the knob. The round-161 indexsplitval three-arm
bracket is the adoption-decision template.
