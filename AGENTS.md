# AGENTS.md — how to work in this repo

> All edits in this repository are AI-generated (OpenCode agents running GLM, by Z.ai);
> the README banner carries the provenance disclaimer. This file is the working
> conventions digest — pointers to the real trackers, not a second copy of them.

## What this repo is

The EXL3-only **promoted native line** for GLM-5.3-Flash on a two-GB10 pair — one **head**
host (rank 0 + API) and one **worker** host (rank 1); this site's real hostnames,
addresses and devices live in git-ignored `scripts/local.sh` / `docs/SITE.md` —
served by TensorFold's **native CUDA
engine**. It **IS the production deployment** ((user) round-138/139 promotion): the
promoted native stack serves opencode on 8000 from this repo's config, and testing
windows run from the same repo — the old Python recipe is retired (its GitHub repo
points here), and comparisons are native-vs-native: current production against
current testing.

Hard boundaries, never crossed:

- **Production's lifecycle is autonomously managed (user, round 129)**: the window
  flow and test dances stop production for GPU work and restart it on EVERY exit
  path; the crash-net restarts it whenever it is down with no window running. The
  guardrails: production always comes back; production's code/config is never
  modified beyond the intent-keyed port; test phases probe the testing serve
  read-only. **The ports are intent-keyed (user)**: production started FOR OPENCODE
  serves 8000 (the promoted repo's config); a stack started FOR TESTING serves
  8001 (`PORT=8001 ./scripts/start.sh` — the promoted repo IS the baseline arm now);
  opencode never connects to 8001. **Separation runs through the autonomous window flow, never ad-hoc
  (user, round 132)**: when a phase starts a testing serve on 8001 it stops the
  8000 stack first (the two never share the port — the round-132 duel
  refusal: "port 8001 is already in use", the round-139 void: the duel restarted
  the ours arm without stopping the 8001 stack first) and restarts the 8000
  stack after; production
  itself is stopped/restored only by the window flow's entry/exit paths.
- This line is **EXL3 only** (the NVFP4 route has its own repo) and the context goal is
  **524,288 tokens — nothing above**.
- **Every quality/perf metric runs on the clean testing port 8001** — never
  tool-eval-bench or any load against production's live 8000 (user, round 132: it
  negates the testing environment; any such result is invalid). Production-vs-us
  comparisons are NATIVE-vs-NATIVE (the round-139 (user) directive): the duel's
  baseline arm is THIS repo's own promoted config started FOR TESTING on 8001
  (`PORT=8001 ./scripts/start.sh`) — the promoted repo IS the baseline arm; the
  retired Python recipe's pairs are history.
- **Vision tests use the repo's own vision assets — never ad-hoc fixtures, never
  files scavenged from other tools' trees (user, round 132)**: `assets/vision/`
  (`manifest.json`: the synthetic byte-verified `_quadrants.png` + 3 CC-licensed
  photos with agent-verified ground truth) via the repoed runner
  `scripts/vision-suite-probe.py <base-url> <out-json>`. The round-132 SVG sanity
  was an invalid test — the tower wants raster; the suite exists so no test ever
  improvises an image again.
- **Nothing is posted upstream** (no issues/PRs to ashhart/TensorFold or other repos).
  Findings for upstream are written into `docs/ECOSYSTEM.md` as data.
- **GitHub issues on THIS repo may be answered by the agent (the user, 2026-11-23)**:
  review the request against the repo's receipts, state plainly whether it can be
  done, and **always open the response with a clear "this response is AI-generated,
  not human" statement** — on every issue reply, no exceptions.
- Site identity (hostnames, IPs, ssh targets, rail devices, HCA names) lives only in
  git-ignored `scripts/local.sh` / `docs/SITE.md`. **Never commit it, in any file**:
  committed prose says "the head" / "the worker", never a hostname, address, netdev
  or HCA name.

## Where evidence and decisions live — use these, don't spawn alternatives

| Need | The tracker | Not this |
| --- | --- | --- |
| **The current status snapshot** | **`README.md` — current status and pointers ONLY; no history** (a bullet states one current fact in 1–3 lines and points at the receipt doc; flip/qualification narratives, bump-arc chronologies, and "what happened in round N" prose belong in LAUNCH.md and the ledger — the round-207 de-creep is the shape: Checkpoint / Engine / Serving state / Live verification, four bullets) | round references, narratives, duplicated scoreboards |
| Run receipts, raw outputs | `results/campaign-*/` (one dir per run, on the head's checkout) | ad-hoc scratch dirs or files |
| **The production-vs-native scoreboard** | **`docs/DELTAS.md`** (+ `docs/perf-anchors.tsv` for the chart's pairs) | second copies in the README or PERF_PLAN |
| Session log, decisions, incidents | `docs/LAUNCH.md` — **append-only**, one `## (round N)` header each; carries the current week, earlier weeks archived immutable in `docs/log/2026-WNN.md` (navigation across all weeks: the generated `docs/LAUNCH_INDEX.md`) | new log files |
| Matrix status, open items, result tables | `docs/TOOL_EVAL_TESTING.md` — the ledger | per-round summary files |
| Gate definitions + the native-line receipt | `docs/VALIDATION.md` | new gate docs |
| Production-vs-native comparison | `docs/DELTAS.md` | — |
| Upstream/community watch | `docs/ECOSYSTEM.md` | — |
| Port queue + staged port recipes | `docs/PORT_QUEUE.md` | working notes in scratch files |
| Context-ladder math and its outcome | `docs/CONTEXT_512K_PLAN.md` | — |
| This site's real values | `docs/SITE.md` (git-ignored) | — |

## Rules of the road

- **The discipline layer (the user, round 140 cont. 5) governs every launch.
  The aim it serves: the fastest, highest-quality GLM 5.3 Flash available.**
  - **The stage brief — no brief, no launch.** A window's round entry states,
    before the launch: the question, the value-if-yes (a user-visible number
    it could move), the cost, the alternatives rejected, and the kill
    criterion. The receipt answers against the brief.
  - **The value gate.** A battery's criterion names the user-visible number
    it could move, not compliance with an engine's advice line. A criterion
    that measures compliance gets rewritten as the value question underneath.
  - **Adversarial staging verification.** A phase that just failed is
    re-verified against its OWN failure mode before re-launch (the failure
    replayed, not the happy path re-checked). `scripts/phase-lint.sh` runs
    mechanically inside `autonomous-launch.sh` and refuses the launch on
    unguarded-grep/unknown-env/arm-distinctness findings — the window-33/34
    burn classes plus the w52 A/A class (the arms' inputs are checked for
    trivial equality; the dynamic half is the phase's own duty: name each
    arm's distinguishing input and verify it reaches the binary).
  - **Measure the constants before the window, not in it.** An instrument
    whose arithmetic depends on engine-side constants (token costs, page
    alignments, key layouts) is desk-calibrated FIRST — the two-point
    measurement, the tokenizer's word costs, the alignment arithmetic —
    never discovered one GPU window at a time (the w52-60 burn: nine voids
    of page-alignment arithmetic that a CPU-side calibration would have
    closed before the first launch). The aligned-probe-oracle skill carries
    the method; the stage brief names which constants the instrument
    assumes and where each was measured.
  - **Cite the closest prior instrument.** A stage brief that re-shapes a
    past instrument must name the closest prior one in the repo's history
    and diff its shape against the new design (w52 inherited the warmttft
    probe shape when the fork-era skipqual instrument already used
    page-aligned prompts — the correct shape was in the repo's own record).
    A sitting that cannot name the prior instrument re-reads the record
    before staging, not after a void.
  - **The hit-rate watch.** The round summary counts windows voided vs run;
    above half void in a round, the loop pauses launches until the process
    itself is reviewed.
  - **Fewer, bigger windows.** Instruments that share a serve batch into one
    window; a sitting with no stage brief launches nothing.
  - **State docs keep pace with the loop.** The append-only docs (LAUNCH,
    PORT_QUEUE) update same-sitting; the STATE docs (README's status block,
    DELTAS's header/rows, the ledger's open items, the anchors) update in the
    same sitting the qualified fact lands — the round summary includes the
    state-doc sweep, and a post-window checklist item verifies the engine
    pin, the streak count, and the dated headers.
  - **The weekly log cut.** `docs/LAUNCH.md` carries the current week's log
    only; after a Monday's first sitting, the finished week moves verbatim
    into `docs/log/2026-WNN.md` (immutable once cut — never edited or
    appended), `docs/LAUNCH_INDEX.md` regenerates, and the round summary
    records the cut. The same retirement rule covers the other accumulators:
    `docs/watch-archive.md` (ECOSYSTEM's dated watch entries),
    `docs/eval-history.md` (the ledger's completed round arcs),
    `docs/perf-history.md` (PERF_PLAN's retired sections) and
    `patches/RETIRED.md` (the retired instruments). Digests read the living
    doc plus only the index and the current week — never all the archives.

- **Every number in the docs quotes a receipt** — a file in `results/` or a LAUNCH.md
  entry. No number without a run behind it. Correcting a wrong number gets a round
  entry explaining the withdrawal; never edit it silently.
- **Parallelizable reading is subagent work (user, round 139)** — independent,
  read-only scans (upstream/fork reviews, reference inventories, doc digests)
  are delegated to subagents (at most TWO in flight) while the main sitting
  keeps the hands-on, state-mutating work (commits, patches, launches)
  serialized. Subagents report findings; they never commit, push, launch, or
  touch production. **A window may not launch while any subagent is still in
  flight** — the window stops production, and a scan reading the head mid-stop
  reads a moving machine; every subagent completes (its findings digested) or
  is explicitly cancelled before the launch goes out.
- **A new measurement is a phase in `scripts/run-qualification.sh`**, not a one-off
  script. The campaign is phased (`.done` markers, `PHASES=` selectable, `FORCE=1`
  re-run), production-guarded, and its receipts ARE the evidence chain. Session-specific
  phases say so in their comment and are deleted when they retire.
- **Version pins go in `scripts/local.sh`** (`TF_REPO`/`TF_COMMIT`), never the session
  env: `start.sh`'s auto-prepare re-resolves the default ref whenever the config
  fingerprint changes and silently drops a session pin (round 7's window was voided on
  exactly this; `local.sh.example` carries the example).
- **Never edit `scripts/*.sh` or `config.sh` while a campaign is running** — bash
  re-reads scripts lazily, and `config.sh` is re-sourced by every restart.
- **GPU windows run inside the standing autonomous loop (the next bullet)** — the
  (user) handover is the loop itself. Outside its shape (a new instrument class, a
  window the perf plan doesn't state as the next step, anything touching
  production itself) they are the user's, asked first. Long runs go under `nohup`
  on the head with the console at `/tmp/<name>.console`, not in a foreground ssh.
- **The launch is the LAST action of a sitting (user, round 133 — confirmed working:
  no launch has cut a sitting's work off midway since)**. Finish every task first —
  the docs, the digests, the commits, the pushes, the head's ff-only — then launch
  at most ONE window and go dark until the poke. The launch command takes the phase
  list as its ARGUMENT: `RC_PATCHES="a.patch,b.patch" scripts/autonomous-launch.sh
  "phase summary"` (space-separated, `summary` last; a `PHASES` env var is silently
  ignored — cont. 69's window ran only part of its list that way). A sitting with
  nothing to test launches nothing.
- **The autonomous loop is the standing mode (user) — its map, all four scripts in
  this repo**: `autonomous-launch.sh` (on the head; the ONLY launcher — syncs to
  origin/main, refuses a double launch via the flag file, validates the phase
  names against the known set, runs phase-lint, honors DRY_RUN=1 (every gate,
  no window), starts the window detached) → `autonomous-window.sh` (detached; the only thing allowed to stop
  production, always through the production repo's own stop/start scripts which
  handle BOTH ranks; runs the phases; restores production on EVERY exit path via
  the EXIT trap) → `autonomous-cron.sh` (the head's 5-min cron: production down +
  no window flag → restart through the production repo's start.sh; hands off
  while a window is in flight) → `autonomous-poke.sh` (the agent host's 5-min
  cron: production up + the newest campaign unpoked → POSTs the wake into this
  session's durable prompt inbox).
  The woken sitting digests the receipt the same sitting and launches the next
  window last — the loop closes itself. The skills `autonomous-agent-wake-loop`
  and `opencode-agent-wake` carry the mechanism's generic form (the wake vector,
  the marker discipline, the two-cron split).
- A round's digest updates **the same sitting**: LAUNCH.md (append), the ledger's
  status items, any affected plan doc, and the README status table when a qualified
  fact changes. When a comparison metric changes, also update `docs/perf-anchors.tsv`
  (the standing chart's data) and re-run `scripts/render-perf-chart.sh <tsv>` — the
  chart
  SVGs are generated, never hand-edited: one bar = our performance as % of
  production, time metrics inverted, higher always better; the truth, bad or good.
  The guard and the campaign's summary phase flag a stale chart via `--check`.
- `config.sh` defaults track the **qualified optimum** (with receipts cited in
  comments) — a bare `./scripts/start.sh` serves them. Site-only values (worker,
  rails, identity) stay in `local.sh`.
- User decisions are recorded as "(user)" in the LAUNCH.md round entry, with the
  reasoning — they override agent judgment.

## Commit and sync protocol

Edit locally → commit (message names the finding, not the file) → push → on the head:
`git fetch origin && git merge --ff-only origin/main` (ff-only, never rebase shared
history). **The committed pre-commit hook runs the docs guard on every commit** —
activate it once per clone with `git config core.hooksPath scripts/hooks`; a failing
check blocks the commit until the doc it flags is fixed. Campaign receipts live on the
head's checkout under `results/` and are not committed — quote them from there.

## The line-length rule (the user, round 150): 80 columns in programming files

- **Lines in programming files stay ≤ 80 characters** — scripts/*.sh, config.sh,
  *.py. Readability is the rule; no after-the-fact negotiation per line.
- **Enforced as a ratchet by the docs guard** (check 8): the count of >80-char
  lines per file lives in `scripts/.line-length-baseline`; a commit that GROWS
  any file's count fails the guard — the curve only bends down. The ~1,270
  pre-existing long lines are grandfathered (mass-rewrapping live loop scripts
  and byte-exact patch members is churn the repo avoids), not exempted one by one.
- **Exempt**: `patches/*.patch` (their embedded diffs are byte-exact against the
  store replay — rewrapping one breaks the replay), the docs/*.md prose files,
  and the generated chart SVGs.
- **New code wraps as it is written**: continuation lines (`\` in shell, implicit
  string join in Python), and long literals split into named pieces — the
  round-150 sitting rewrote its own drop020val phase and the identity guard to
  comply before committing.

## Gotchas that have already cost us (don't relearn them)

- Bench **tg128 rows divide by TOTAL time** — prefill pollutes short generations at
  depth. Steady-state probes (long generations, e.g. max_tokens 2048) are the honest
  decode instrument.
- **Whole-envelope sha is not a determinism instrument** (envelope `id`/`created`/
  metadata vary per request on every engine). Gates bind on normalized `content_sha`.
- **`cached_tokens` in usage is unwired** (0 even on cache hits) — cache-hit
  verification is content + the `/metrics` counters (`tensorfold_cached_tokens_total`
  via goshi's exporter).
- **fp8 KV × `TF_KV_PAGES=on` is THE adopted serving mode** (the 1106 marriage + the
  pagerows/selist fixes, round 133) — the old "bf16 is the only paged path" warning
  died with the marriage; the mode is receipted end to end (§2 on both KV cells, the
  depth ladder, hardmode, the duel).
- **config.sh knobs have TWO forwarding paths, and they fail differently** — the arg
  builders consume shell variables directly (`KV_CACHE` → `--kv-cache`), while
  `env_args()` forwards TF_*/NCCL_* from the EXPORTED environment (`env | grep`).
  A default added on the wrong path fails silently: the serve line's memory
  arithmetic is the only witness. Defaults for env-forwarded knobs must be
  `export`ed (the KV_SHARE adoption was smoke-caught on exactly this), and **the
  bare config is smoke-tested after ANY default change** (the adoptsmoke phase
  pattern — read the serve line, don't trust the probe alone). **Site
  local.sh knobs ride the same rule (round 181)**: `TF_GLM_GATHER_POST=0` bare in
  local.sh reached the serve nowhere — the knobs must be `export`ed there too; the
  decisive comparison is the CONTAINER's env (docker inspect) against the
  qualified serve's, not the config files, which lie through forwarding paths.
- **A check that reads a site file names WHICH checkout it reads (round 180)** — a
  grep against the wrong repo's local.sh printed "the rank secret already present"
  and hid a missing value through a full promotion sitting. The two repos' scripts
  do NOT share structures the testing line grew: any promotion step that touches a
  production repo script is audited against the production checkout's ACTUAL file,
  and a verification echo carries the path it read.
- **One quoted argument per `K=V` pair in restart calls** — joining pairs into a
  single string makes `env` set ONE mangled variable (the resweep window burned on
  it; prepare's error named a hub dir with `MODEL_REVISION=main` inside — read
  error text for embedded pair syntax before suspecting the cache).
- **`git rev-parse <tag>` yields the annotated TAG OBJECT, not the commit** — a pin
  field needs `<tag>^{commit}` (the v1.2.3 pin would have checked out a tag object).
- **A phase's refusal path prints the prepare/start log's tail** — the error must
  land in the receipt, not hide in the campaign log (the resweep's first run didn't
  self-diagnose and the window was wasted).
- **A launcher is not a test harness** — replay a launcher's refusal paths with
  inputs that CANNOT pass the gates (a bogus phase name), never with the real
  launch arguments: the valid-arguments "replay" IS a real launch (window 35's
  recovery sitting ran its replay on the agent host and started a stray window;
  the site guards contained it, but the shape was one guard away from a real
  stop). DRY_RUN=1 now runs every gate with no window (round 141) — use it for
  the replay; the per-sitting manual bogus-phase replay is retired.
- **Thinking eats small `max_tokens`** — gate probes use ≥1024.
- **`VAR=x func` persists in bash** — any function that overrides a config variable
  (e.g. `SERVED_NAME`) restores it after the override; keep that pattern for any new
  override.
- The engine's admission refusal prints its own arithmetic — a refusal is a receipt,
  not a failure; record it instead of retrying blind.
