# The stage brief — needlenothink: the needle at the window's edge with
# thinking off, on the updated bench (the (user) 2026-12-08 request)

## The question

The stdmetrics needle lost the ~510K column twice (request-failed,
never reaching the engine) while v1.3.8 passed 20/20 with
byte-identical configs. The (user) hypothesis: 522,240 is very
close to the 524,288 window, "especially if reasoning is turned on
— as GLM is pretty talkative it could fill the context easily with
its verbal thinking". Is there an option to turn thinking off for
the needle test — and does the updated bench (now 3.2.1.dev4)
change the needle? Does `--no-think` recover the 522K column?

## The desk checks (done, before this window)

- **The bench's own switch exists**: `--no-think` builds
  `chat_template_kwargs: {"enable_thinking": false}` into every
  request (cli/arg_validation.py `_build_extra_params`). Desk-proven
  against our live engine: a tiny request with the kwargs returned
  content only, no reasoning, 3 completion tokens.
- **The engine's own warning supports the hypothesis**: during the
  needle510 cells the engine logged "a reply reached max_tokens
  while still thinking, so its content is empty and its text is all
  in reasoning_content". The needle's answer budget is 256 tokens
  (retry 2048 once, capped to window headroom). At a 522,240-token
  prompt the headroom is exactly 2,048 — the retry budget itself —
  and the md warns the 4-chars/token estimates run low, so the
  true prompt can be larger. Thinking eats the budget; the retry
  can breach the window; the request fails before the engine logs
  a prompt. The arithmetic fits every observation.
- **The 3.2.1 update does not touch the needle**: the four commits
  after 3.2.0 are MMLU-Pro (#383/#384/#385 — a new plugin), CodeQL
  fixes (#382), and dependency bumps. No needle, scoring, or
  transport change. The needle instrument is the same; the version
  gate must accept the dev version string
  (`tool-eval-bench 3.2.1.dev4+g638fc4d16` — the gate parses the
  last token of `--version`).
- **The card best practice (the (user) request, from the upstream
  docs)**: the recommended full-card line is ONE run carrying
  everything the card's panels feed — `--seed 42 --perf
  --perf-preset long --needle` plus the accuracy plugins
  (`--gsm8k --mmlu --ifeval`; the card's own empty-sections tip
  names exactly these) — then `card --hardware "..."`. Our line
  adds `--hardmode` (the 94 chain) and `--no-think` per this
  brief's question. The PNG path (`card --png`) needs the `[card]`
  extra (resvg-py) — NOT installed; the SVG renders fine today.
- **The bench's standalone `bench --perf-only --perf-preset long`**
  is the documented long-grid form; our battery already carries it
  inside the one run.

## The window

`needlenothink`: needle-ONLY on the updated bench with `--no-think`,
the FULL grid (20 cells; the 522K column is the question — the
(user) reopened it with this hypothesis after ruling it outside the
tested operating point; this window measures the column under
thinking-off, it does not re-open the gate). The receipt records:
the per-column retrieval (the 522K column recovered or not), the
348K column's read under thinking-off (the gate's operating point
— 15/15 there is the standing gate), and the engine's lines during
the cells (the same capture the needle510 phase used).

## The value-if-yes

- The (user) hypothesis confirmed or refuted with an instrument
  (the column recovers under --no-think, or it fails again — both
  are receipts).
- The needle instrument gains its thinking-off configuration, the
  bench's own flag — the future battery can carry the needle under
  the flag the operating point calls for.
- The card's needle panel stops rendering an unmeasured column
  once the 348K gate holds and the 522K read is explained.

## The cost

One window: the testing serve on 8001 for ~40 min (the full grid at
parallel 2; the 522K cells dominate — five cells x ~390 s prefill
at the measured rate, halved by parallel 2). Production untouched.

## The kill criteria

- The bench exits non-zero → the receipt records the partial.
- The 522K column errors again under --no-think → the column is
  CONFIRMED outside the tested operating point regardless of
  thinking; the gate stays at 348K; the receipt records it and the
  question closes with the engine-side difference named as the
  remaining unknown.
- The serve refuses → the window dies before the bench starts.

## The closest prior instrument

`stdmetrics` (campaign-20261208-084415 + the A/A 100900): the same
restart discipline, the same needle grid, the same storage path.
The diff: needle-only (no hardmode/perf — the question is the
needle), the `--no-think` flag (the bench's own thinking-off
switch, desk-proven against our engine), and the updated bench
(3.2.1.dev4 — the version gate updated; no needle change upstream).

## The alternatives rejected

- **The full best-practice card battery here** (perf + hardmode +
  gsm8k + mmlu + ifeval + needle, one run) — the complete-card
  line is the NEXT battery once the needle question closes; a
  card rendered from a run whose needle section is the open
  question would carry an answer the next window could invalidate.
- **`--needle-lengths 522240` alone (the needle510 shape)** — the
  single-column read answers only the column; the full grid under
  --no-think also re-grounds the 348K gate read and the lower
  columns in the same window, for ~the same cost.
- **Thinking-off as the new default for every instrument** — the
  question here is the needle at the window's edge only; the
  hardmode chain's 94 is a thinking-on receipt and stays one.
