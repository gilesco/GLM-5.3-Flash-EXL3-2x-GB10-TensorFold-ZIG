# The stage brief — benchcard320: the v3.2.0 full results card

## The question

Does the promoted stack (v1.3.8 + the re-anchored store + the #5679
restore knobs) score on tool-eval-bench **v3.2.0's own card pipeline**
— perf, hardmode, and the NEW needle-in-a-haystack — and does the
rendered card replace the retired perf-vs-production chart as the
README's headline image?

## The value-if-yes

- A user-visible artifact: the README's results card becomes the
  v3.2.0 card — perf + hardmode + retrieval in one image — instead of
  the retired python-era comparison chart.
- The needle grid is NEW evidence: retrieval quality at 1K..522K
  tokens × 5 depths on the 524,288-window serving config.
- The hardmode score re-dates on v3.2.0 (the 94 chain's era moves).

## The cost

One window: the testing serve on 8001 for ~2 h (the last combined
bench was ~21 min; the needle grid adds ~60 min of prefill at the
measured 1,524 tok/s: 20 cells ≈ 5.24 M prefill tokens). Production
is never touched — the window flow's own stop/start around it.

## The instruments (the constants measured on the desk, before)

- The bench: v3.2.0 verified on the head (`tool-eval-bench --version`);
  the v138cand battery ran v3.1.0 — the score does NOT cross-compare
  (the receipt records both eras).
- The storage: `$REPO/data/benchmarks.sqlite` (CWD-relative — the
  phase runs from the repo root, verified: the v138cand run landed
  there, session `ffcc95b5…` family; the card rendered from it in
  the desk rehearsal).
- The card: `tool-eval-bench card` renders from the stored session;
  the desk rehearsal produced a card from the v138cand run.
- The needle: the window auto-detected (our serve advertises 524,288);
  5 depths × 4 lengths = 20 cells; the per-cell timeout auto-scales
  (747 s at 522K tokens — no cell can time out at our prefill rate);
  the grader is thinking-aware (`final_answer_text` handles the
  reasoning model, retries at 2048 if the answer is truncated).
- The needle runs at the run's `--parallel 2` (two cells in flight;
  the pool holds three 524K windows — two big fills fit).

## The phase

`benchcard320`: the testing serve restarts on the qualified config
(DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 +
the knobs — the run_gates discipline: the knobs ride the restart),
then ONE bench invocation carries `--perf --hardmode --needle
--parallel 2 --seed 42`, and the card renders from the stored run
into `results/<campaign>/card/` and is committed as
`docs/results-card.svg` (the README's embed moves from the retired
chart).

## The kill criteria

- The bench exits non-zero on the needle section → the receipt
  records the partial; the card renders from what landed; the README
  swap waits for a clean re-run.
- The serve refuses or the witness misses → the window dies before
  the bench starts (the standing restart gates it).
- No score claim crosses eras: the v3.2.0 hardmode score does NOT
  extend or compare the 94 chain (v3.1.0 receipts) — the receipt
  carries both, labeled by version.

## The closest prior instrument

The v138cand battery's `bench_cell` (campaign-20261202-141357): the
same `--perf --hardmode --parallel 2 --seed 42 --timeout 240
--no-live` shape, the same storage path, the same restart discipline.
The diff: v3.2.0 adds the needle section and the card command; the
phase folds them into one invocation and renders the artifact.

## The alternatives rejected

- **A live production-side run on 8000** — forbidden (round 132).
- **`--needle-only` as a separate run** — two runs fragment the
  card's session grouping; one invocation keeps the card's panels
  fed from one session.
- **Re-using the v138cand stored run for the card** — it lacks the
  needle section (v3.1.0) and the card's empty-sections tip says
  exactly this.
