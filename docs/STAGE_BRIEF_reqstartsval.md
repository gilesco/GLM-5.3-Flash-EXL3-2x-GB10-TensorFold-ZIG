# STAGE BRIEF — reqstartsval: the TF_GLM_REQUEST_STARTS=1 A/B

## The question

Does cutting prompt passes at a request's message starts (instead of
the last 2,048-row point) move the warm multi-turn resume cost at our
serving profile? The knob ships in our pinned v1.4.2 (#3147, for
#3109): with `TF_GLM_REQUEST_STARTS=1`, a chat's next turn resumes at
its previous turn's history start — the warm pass after each reply
lets the next turn skip re-filling the whole prior exchange. This is
the round-139 cont. warm-turns item UPSTREAM NOW: our own 019-warmturns
port (the fork's 0104) measured the mechanism's warm value at
**nothing** on the shared-page store base (off2 6194 vs on2 6292 ms)
and was PARKED. The upstream rewrite runs on the COPY-OUT store —
the base our line now serves — so the value question re-opens fairly.

## The value-if-yes

- The warm multi-turn resume moves (the within-session resume delta,
  the round-139 warmturnsqual instrument): a decode-feel win on every
  multi-turn opencode conversation — the turn-to-turn wait.
- The composition check matters as much as the speed: the knob is
  REFUSED at startup with `TF_KV_SHARE` above 0 — our copy-out default
  (`TF_KV_SHARE` empty) composes by construction, but the window must
  witness the refusal check pass on the LIVE serve (the startup env is
  the witness).
- Flat on the resume instrument: close WITHOUT adoption and retire the
  question for good — our own 019 measurement said the kept-state
  substrate already carries what the warm pass adds; if the upstream
  rewrite reads flat on the copy-out base too, the warm-turns class is
  measured out on BOTH store shapes.

## The arm-distinguishing expectation (named up front)

The mechanism adds a warm pass after each reply — the greedy witness
(`80cc3802…`) must stay IDENTICAL on all three arms (the pass is
content-neutral by upstream's receipt; a moved witness kills the
adoption). The value cell is the warm multi-turn resume (the
round-139 warmturnsqual shape: the within-session follow-up turn's
time-to-first-token against the history), NOT the cold prefill — the
cold path is untouched by design and does not judge.

## The arms (order-matched, the round-141 keepseqsval shape)

default(1) → `TF_GLM_REQUEST_STARTS=1` → default(2), each arm the
warm multi-turn resume instrument (a fixed two-turn conversation on a
fresh serve; the second turn's TTFT is the value cell) + the steady-
state decode bracket (the knob adds warm passes between requests —
their cost must not eat the resume win) + the greedy witness + the §2
gates on the ON arm. The value cell judges against the bracketing
defaults' mean inside the ±5% order-matched band.

## The desk-calibrated constants (measured before the window, not in it)

- The greedy witness `80cc3802…` — the standing reference (the
  v142val receipt campaign-20261210-104542).
- The warm-resume anchors: the copy-out volley 4.54 s / the warm-solo
  1.134 s (the sharequal receipt) and the round-139 warmturns ON/OFF
  pair (6292/6194 ms on the retired shared-page base) — the past
  reading the copy-out re-measure must beat or match.
- The refusal surface: `cuda_env.zig` refuses the knob with
  `TF_KV_SHARE` above 0 or `--learn-conversations` — the copy-out
  default passes the first check by construction; the window's ON arm
  must log a clean startup on the LIVE serve.
- The knob is rank 0's alone to read (`requestStarts()` notes rank 0
  sends the cuts and DFlash2's kept rings to the other ranks) — the
  env must reach rank 0's container specifically.

## The safety net

- The §2 exactness gates ALL PASS on the ON arm; the greedy witness
  IDENTICAL on all three arms.
- The vision suite on the ON arm.
- Env-only: no patch, no rebase, no image rebuild; `env_args()`'
  EXPORTED-env forwarding carries it (the round-181 lesson — the
  container's env is the witness).

## The kill criteria

- The witness moves on any arm: kill.
- A §2 gate fails on the ON arm: kill.
- The warm resume flat inside the band: close WITHOUT adoption — the
  warm-turns class is then measured out on both store shapes, and the
  item retires for good.

## The closest prior instrument

The round-139 cont. 14-15 warmturnsqual battery (the deepened ~9-10K
loop instrument, the witnessed-state gate, the four-arm drift control)
— re-used with the copy-out base and the upstream knob replacing the
019 patch. The round-161 indexsplitval bracket is the
adoption-decision template.
