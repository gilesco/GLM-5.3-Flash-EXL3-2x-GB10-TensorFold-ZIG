# STAGE BRIEF — sharequal: the copy-out mode qualified through the
# standing gates + the resume-cost measurement

## The question

The giantshare A/B named the actor (round 202 cont. 11): the
shared-page store path carries the giant-cell fault; the copy-out
shape (`TF_KV_SHARE` empty) ran the full 522K column 5/5 CLEAN at
100% — zero CUDA lines on either rank. Every branch of the user's
decision (switch the default / targeted repair / both) needs the
same data first: **is the copy-out mode qualified through the
standing gates, and what does its resume cost actually measure on
this line?**

## The value-if-yes

- **The gates ALL PASS + the resume cost measured**: the user's
  decision is informed end to end — the copy-out mode is a
  qualified serving mode whose 522K column works, with the
  round-133-cont-74 win's magnitude re-measured (the concurrent
  4-prefix volley: the shared-page mode's 7.41 s vs the host
  store's 12.29 s — −40% — is the win copy-out gives back).
- **A gate FAILS**: the copy-out mode is NOT a drop-in default —
  the decision narrows to the targeted repair, and the failure
  names the surface.
- **The resume cost explodes vs the 12.29 s anchor**: the mode
  trade's cost side is bigger than recorded — the decision weighs
  it honestly.

## The arms (one arm — the qualification battery on the copy-out mode)

The whole phase serves ONE config: the promoted config +
`TF_KV_SHARE=` empty. The parts:

1. **§2 gates (g1/g2/g3, run_gates)** — determinism, the
   content-shape gate, the resume gate (g3 resumed=fresh matters
   MORE here: it exercises the copy-out resume path directly).
2. **The concurrent 4-prefix volley** — the round-133-cont-74
   instrument re-run on the copy-out mode: 4 concurrent prefixes
   served warm; the aggregate wall time vs the recorded 7.41 s
   (shared-page) and 12.29 s (the host store) anchors.
3. **The resume-cost probe** — a warm prefix resume (the host
   store's path) vs a fresh prefill, timed; the copy-out mode's
   resume rides the host store's copy-back.
4. **hardmode at parallel 2** (the (user) round-197 ruling: never
   concurrent long prefills on the needle; hardmode parallel 2).
5. **The vision suite probe** (the repo's own assets; the
   runner `scripts/vision-suite-probe.py`).
6. **The needle gate 348K/15-15 + the 522K column** — the gate is
   348K (the (user) round-195 ruling); the 522K column rides the
   same run as the mode's headline claim (now expected 5/5 per
   the giantshare receipt).
7. **The value bracket** — the steady-state decode default(1) →
   default(2) order-matched cells.

## The instrument assumptions — measured, not assumed

- **The copy-out mode's arm-check**: the container env carries
  `TF_KV_SHARE=` EMPTY on both ranks (the giantshare receipt's
  verified check) AND the idle lines show `store 0` with free
  returning up between cells.
- **The volley anchors are recorded**: 7.41 s (shared-page,
  campaign-20261106-092703) and 12.29 s (the host store) — the
  config comment cites them.
- **The needle gate is 348K/15-15** (the (user) round-195 ruling);
  the gate's arm reads it on every engine this week.

## The cost

One window: one serve (~90 s) + the gates (~4 min) + the volley +
the resume probe (~3 min) + hardmode p2 (~6 min) + the vision
(~2 min) + the needle 20-cell grid at 348K-cap plus the 522K column
(~25 min at parallel 1). No fingerprint change (TF_KV_SHARE is an
env knob; the store stays the qualified one).

## The kill criterion

The serve refuses, or g1 determinism fails (the mode changes
content): the window voids and the receipt records the refusal.

## The receipt

`results/<campaign>/42-sharequal.md` — the gates' PASS/FAIL lines,
the volley aggregate vs the anchors, the resume probe, hardmode,
the vision, the needle (the 348K gate + the 522K column), the
value bracket.
