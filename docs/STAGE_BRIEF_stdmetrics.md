# The stage brief — stdmetrics: the performance metrics standardize on
# tool-eval-bench (the (user) 2026-12-08 request)

## The question

The repo measures performance with several bespoke instruments (the
2048-token decode bracket, the warm-TTFT probe, the A/A re-grounds,
the duel) while the headline card carries tool-eval-bench's own
numbers — two vocabularies for one engine. Can the line standardize
on the bench's own pipeline: one battery on the promoted v1.4.0
config whose stored cells RE-DATE the anchors' rows and whose card
re-renders as the README headline, so every public number quotes
one instrument?

## The value-if-yes

- The README's headline card re-renders on the PROMOTED engine
  (v1.4.0 + the store + the knobs) — the current card dates from
  the v1.3.8 battery (campaign-20261204-152458).
- The LONG preset (`--perf-preset long`) feeds the card's long-
  context panel and produces the depth×TTFT series WITH prefix
  caching (cold + cached follow-up at each depth to 131K) — the
  same shape the bespoke warm-TTFT instrument measured, now from
  the standard tool.
- The anchors' rows re-date FROM the bench's stored cells (the
  receipt carries the extraction), ending the two-vocabulary state.

## The cost

One window: the testing serve on 8001 for ~2 h (hardmode ~20 min,
the needle grid ~60 min at the measured ~1,600 tok/s prefill, the
long perf grid ~15 min). Production never touched — the window
flow's stop/start around it.

## The instruments (the constants desk-measured, before)

- The bench: v3.2.0 on the head (`--version` gate, the last-token
  parse — the b2412e1 lesson). The storage db is CWD-relative
  (`data/benchmarks.sqlite`) — the phase runs from the repo root.
- The long preset's grid (read from the bench's source,
  `runner/perf_presets.py`): pp 2048 / tg 128 / runs 3; a
  concurrency pass at depth 0 (c=1,2,4), then a depth pass
  (0, 16K, 32K, 64K, 131K) at c=1 with `--enable-prefix-caching`
  so each depth records the cold prefill AND the cached follow-up.
  The served window (524,288) holds every cell.
- The card: `tool-eval-bench card <session>` renders from the
  stored session (the benchcard320 method).
- The needle: auto-detected window (524,288), 20 cells, the
  thinking-aware grader.
- The tg semantics: the bench's `tg_tps` is the generation-window
  rate (the d0 c1 cell read 54.0 t/s vs the standing bracket's
  74.5 — different generation lengths, 128 vs 2048 tokens). The
  receipt records both, labeled; the card's numbers ARE the
  headline now.

## The phase

`stdmetrics`: the standing restart on the qualified config (the
knobs ride it — the run_gates discipline), then ONE bench
invocation `--perf --perf-preset long --hardmode --needle
--parallel 2 --seed 42 --timeout 240 --no-live`, the card renders
from the stored session into `docs/results-card.svg`, and the
receipt carries the long-grid extraction (per depth×concurrency:
ttft_ms, pp_tps, tg_tps, cold/cached) ready for the anchors'
re-dating in the digest sitting.

## The kill criteria

- The bench exits non-zero → the receipt records the partial; the
  card renders from what landed; no anchors re-dating from a
  partial.
- The serve refuses or the witness misses → the window dies before
  the bench starts.
- No score claim crosses eras: the hardmode score is recorded on
  its frame; the receipt labels the version.

## The closest prior instrument

`benchcard320` (campaign-20261204-152458, the v3.2.0 card battery):
the same restart discipline, the same one-invocation shape, the
same storage + card render path. The diff: this phase runs the LONG
preset (the short grid's depth ceiling 8K → the long preset's
131K with prefix caching) and adds the long-grid extraction for
the anchors' re-dating; the card's long-context panel feeds for
the first time.

## The alternatives rejected

- **A live production-side run on 8000** — forbidden (round 132).
- **`--perf-only --perf-preset long` as a second session** — the
  card groups panels by session; one invocation keeps the card's
  panels fed from one run.
- **Keeping the bespoke instruments as the headline and citing the
  bench as a cross-check** — the two-vocabulary state the (user)
  asked to end.
- **Re-using the v1.3.8 card battery's stored session** — it ran
  the short preset (no long-context panel, no prefix-cached
  depths) on the pre-promotion engine.
