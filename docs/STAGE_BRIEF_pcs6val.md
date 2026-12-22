# Stage brief: pcs6val — the kept-states store SIZE A/B (4 GiB vs 6 GiB)

## The question

The host has ~12 GiB of memory headroom (the head 12, the worker 15;
2026-12-22). Does funding the kept-states store at **6 GiB** (vs the
qualified 4) hold MORE giant states resident — and does the resume
value survive the larger footprint?

## The value-if-yes

- A user-visible number: giant-session capacity. At 4 GiB the store
  holds ~3 giant (250k-token) states before eviction; at 6 GiB, ~5-6
  (the state-size constant ~7843 bytes/token measured in the
  hostcacheval desk-verify: a 250k state is ~1.9 GiB).
- The turn-2 resume value (~2 s vs ~160 s re-prefill) must HOLD at the
  larger size — no regression from the extra 2 GiB's footprint.
- The 4-state leg: a second planted giant conversation turned-2 BESIDE
  the first, both resumes under ~30 s — the direct proof the extra
  room keeps states the 4 GiB store would have evicted.

## The cost

One window: two arm restarts + the value pairs + the 4-state leg + the
hardmode/needle safety legs (~90 min). Production never touched — the
window flow's own stop/start around it.

## The instruments (the constants measured on the desk, before)

- The state-size constant ~7843 bytes/token — measured on the
  hostcacheval desk-verify (the brief docs/STAGE_BRIEF_hostcacheval.md);
  NOT assumed here.
- The conversation builders are the hostcacheval machinery
  byte-identical: one builder, shared files, the arms' only delta is
  `PROMPT_CACHE_GIB` (4 vs 6), verified in the rank-0 container's ARGV
  (the round-202-cont-44 json-parse lesson applied).
- The turn-2 value bar: < ~30 s (the round-141 bar; the qualified
  value ~2 s). Both arms must hold it.
- The 4-state leg's bar: state-2's turn-2 < ~30 s with state-1 kept —
  the engine's own `prompt cache:`/`resumed at` lines are the
  mechanism witness (the receipt carries them; no assumed state
  counts).
- The closest prior instrument: hostcacheval (the round-141 shape, the
  round-202-cont value re-checks). The delta: the SIZE and the
  second-state leg. The A/A risk (both arms funded) is held by the
  argv witness on EACH arm (4 on A, 6 on B — a mismatch dies loudly).

## The safety legs (riding the arms)

- The greedy witness `80cc3802…` on BOTH arms (the phase carries it).
- Hardmode >= 94 on arm B's serve.
- The needle d50/522K column holds on arm B's serve.

## The kill criterion

Any §-safety miss, the turn-2 value regressing at 6 GiB, or the
4-state leg showing state-2 evicted (its turn-2 re-prefilling) — any
of these kills the 6 GiB funding; production's config stays at the
qualified 4 GiB and the receipt records why.

## The adoption path

On a pass: the (user) decision on the production config's
`PROMPT_CACHE_GIB` (a restart rides it; the flip-rule discipline —
production is the user's to move).
