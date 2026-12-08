# STAGE BRIEF — v141val: the seventeenth bump (v1.4.1, 2ff9f5c33)

## The question

Does the 17-member store re-anchored onto TensorFold v1.4.1 hold the line's
qualified state: the same-bits greedy witness IDENTICAL, the §2 gates PASS,
hardmode holds on the v3.2.0 frame, the vision suite 4/4, the load walls in
band — with the steady-state decode probe as the value read?

## The value-if-yes

The promotion candidate: production moves from v1.4.0 (`ebc4d296e`) to v1.4.1
(`2ff9f5c33`) with every gate green — and the line gains:
- **#6975**: the over-window/over-table admission refusals — the PromptTooLong
  mid-prefill TP-pair teardown class is gone at admission; giant requests
  refuse cleanly by name. This touches the giant-cell crash surface directly:
  a request that cannot fit now refuses BEFORE any prefill work.
- **float32 repetition_penalty** (#3020): a request-side sampling control the
  line never had; no default change.
- **#2856**: shared rounds batch MTP drafts across streams (per-stream
  sampling rules retained) — the decode-window surface our c2/c4 cells read.
- **#7060 TF_GLM_INDEX_SHARE** (default off): opt-in; NOT flipped by this bump.
- The merge composed v1.4.1's `tool_custom` plumbing with our 018-callquote
  own-name rule — the tool-call surface's first upstream collision the store
  has composed rather than retired.

## The cost

One window: the build (~20-25 min, the fingerprint moved: TF_COMMIT + 9
store members) + the gates battery + hardmode + vision + the two timed load
walls. Production untouched (the window flow stops/restores it through the
production repo's own scripts on every exit path).

## The alternatives rejected

- **Skip v1.4.1, stay on v1.4.0**: the user's round-141-cont-50 ruling is
  wait-for-release-then-rebase; v1.4.1 is the release. The #6975 admission
  refusal is also the first upstream change inside the giant-cell crash
  surface since the bisect closed — staying on v1.4.0 forecloses reading
  whether upstream's admission shape moves the crash boundary.
- **Rebase the store by hand-editing the members**: rejected — the composed
  merge tree (branch compose-v141 at c17541aea) is the ground; the members
  regenerated from it state-machine style, the round-trip proved byte-exact
  BEFORE any window (0 diffs, 47 files).

## The stage brief's instrument assumptions

- The same-bits greedy witness (`80cc3802…`) is the standing gate — the
  fork-primary compose must not move it. The one risk: the 018-callquote
  composition changed the tool-parse surface (the custom-view call shape);
  the greedy witness does not exercise tools (no tools offered), so the
  witness is blind to it — the §2 gates' tool cells carry that read.
- The load-wall band: the last three bumps read 84-89 s; the #6975/#7060
  machinery rides the serve path (admission + index-share plumbing compiled
  in but off) — in-band expected; a wall outside 80-95 s names the bump.
- The steady-state decode probe: the value bracket default(1) -> default(2);
  the v1.4.0 baselines stand in DELTAS.md (74.5 tok/s the anchor row).

## The kill criterion

ANY §2 gate FAIL, the greedy witness DIFFERENT, or the vision suite under
4/4: the bump does NOT qualify; the pin holds at v1.4.0 until the failure is
understood. A load wall outside 80-95 s: the bump qualifies on content but
the promotion sync waits on a wall reading.

## The receipt

`results/<campaign>/32-v141val.md` — the phase writes it; the digest sits the
window's wake and moves the state docs (README status row, the ledger's open
item, DELTAS if the value read moves) the same sitting.
