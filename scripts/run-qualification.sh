#!/usr/bin/env bash
# The 0.6.x -> 1.1.x replication campaign: one blank run on the head Spark that
# tests everything needed to work out the way forward for this repo.
#
#   bash scripts/run-qualification.sh            # everything (~3 h)
#   PHASES="parity kvqual" bash scripts/run-qualification.sh   # a subset
#   FORCE=1 ...                                  # re-run even completed phases
#
# What it does, in order (each phase lands a receipt in results/campaign-<id>/):
#   preflight  guards (production untouched), marker, RoCE, CPU clocks, disk
#   reference  one greedy probe captured from production if it is still up
#              (read-only, a single request) — the cross-engine output reference
#              (the prodqual phase retired round 132 (user): metrics on the
#              clean
#              testing port 8001 only — the duel's baseline arm on 8001 is the
#              native-vs-native instrument) + the same-harness tool-eval
#              and perf runs, giving the native engine's 92 its like-for-like
#              production baseline. Prompts to stop production only if GPU
#              phases
#              are also selected.
#   parity     the knob-for-knob mirror of production on this engine:
#              DENSE_BITS=8 HEAD_BITS=8 KV_CACHE=fp8 CONTEXT=524288 + DFlash2,
#              benched with the fixed matrix options (PARALLEL=4, fallback 2)
#   candidate  dense4fp8 at the same window — the ladder candidate's cell
#   kvqual     VALIDATION §2 gates on dense8+fp8 KV at 512K, content form
#              (determinism, drafted=plain, resumed=fresh, concurrent=solo,
#              sampled-seed determinism; the native engine is
#              byte-nondeterministic,
#              so gates compare normalized content — VALIDATION §2 receipt)
#   kvqual4    the same gates on the ladder candidate dense4fp8 (its own
#   receipt)
#   throughput perf-only bench tables (llama-benchy pp/tg) for parity +
#   dense4fp8
#   kvqual4P   the gates on PAGED bf16 KV (TF_KV_PAGES=on): the KV-pages branch
#   pages the
#              bf16 KV path ONLY — fp8 KV and paging are mutually exclusive
#              there (the
#              engine exits on the combination; 87e4417e receipt,
#              campaign-20261023-165319)
#   throughputP the perf-only bench on paged bf16 KV (dense4, 512K window)
#              at 512K — the speed numbers the first campaign's full-eval cells
#              lack
#   (climb/climbP retired round 132 (user): PARALLEL caps at 4 on the 2-node
#   pair —
#   no 5/6/8 tests anywhere; the 5/6/8 refusals at 512K stand receipted in
#   campaign-20261102-081320)
#   depth      the depth gate the forum thread taught us: seeded fact+needle
#              probes at 8k/64k/192k/384k on the fp8-KV 512K config
#              (production's
#              93.9% Cyrillic score is the community bar)
#   cliff      the concurrency cliff: 4-stream decode with vs without one
#              structured-output request in the batch (the draft-truncation
#              mechanism MaTeZZ documented on the vLLM stacks)
#   prefill    corrected probe 3: a ~14k-token prompt's prefill rate
#   rung       the 524288x1 ladder rung: admission line + a depth probe
#   summary    CAMPAIGN.md: verdict per gate + the way-forward recommendations
#
# Safety: this script never touches production (glm53-native-tf, the promoted
# stack — round 138). If production is
# running it captures the reference probe and then STOPS and asks you to stop
# production yourself; with PROMPT=0 it refuses and exits instead.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
source ./config.sh
# THE METRICS PORT LOCK (user, round 132): every quality/perf instrument runs on
# the
# clean testing port 8001 — never against the live production on 8000. One guard
# here
# covers every load arm and probe the script contains.
[[ "$PORT" == "8001" ]] || { echo " !! metrics run on the testing port 8001 only (user, round 132); PORT is '$PORT' — refusing"; exit 1; }
command -v docker >/dev/null || die \
  "docker is required (run this on the head Spark)"
command -v python3 >/dev/null || die "python3 is required"
BENCH="$HOME/tool-eval-bench/.venv/bin/tool-eval-bench"
[[ -x "$BENCH" ]] || die "tool-eval-bench not found at $BENCH"

# THE API-KEY AUTH (the v1.4.5 policy; the v145val window-2 void is the
# receipt): a non-loopback serve requires an API key, and EVERY probe here
# (curl, python-urllib, the bench) must present it. A curl wrapper injects
# the header once; the python probes read TF_API_KEY; the bench sites
# thread TF_BENCH_KEY's flag. No key configured (an older engine or a
# loopback serve): no header anywhere, no flag.
AUTH_HEADER=()
if [[ -n "${API_KEY_FILE:-}" && -f "$API_KEY_FILE" ]]; then
  _k=$(tr -d "[:space:]" < "$API_KEY_FILE")
  AUTH_HEADER=(-H "Authorization: Bearer $_k")
  export TF_API_KEY="$_k"
elif [[ -n "${API_KEY:-}" ]]; then
  AUTH_HEADER=(-H "Authorization: Bearer $API_KEY")
  export TF_API_KEY="$API_KEY"
fi
# The bench's own flag form (17 run sites thread it; empty = no flag).
TF_BENCH_KEY="${TF_API_KEY:-}"
curl() { command curl "$@" "${AUTH_HEADER[@]}"; }

RUN_ID="campaign-$(date +%Y%m%d-%H%M%S)"
OUT="results/$RUN_ID"; mkdir -p "$OUT"
LOG="$OUT/campaign.log"
log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
phase_done() { [[ -f "$OUT/.$1.done" ]] && [[ "${FORCE:-0}" != 1 ]]; }

# the dispatch table: every phase name `want` may request. boottest rides
# the same table (round 227: the 4th-boot discriminator). One line: the
# guard's phase-name check parses it whole (the round-150 ratchet
# grandfathered its length; the line count does not grow).
PHASES="${PHASES:-preflight reference parity candidate kvqual kvqual4 throughput kvqual4P throughputP knobs duel confirm depth cliff prefill rung summary v1310val v140val v141val v142val v143val v144val cardbattery sharequal hostcacheval pcs6val v149val v149perf v149store giant4val v150val knobs2 graphsqual v151val packval chunk4096 opval qkvval mul1val boottest mul1tp1 mul1members mul1widths mul1moe mul1real}"
want() { case " $PHASES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
# Do the selected phases need the testing stack on the GPUs? (everything except
# the
# read-only production passes and the summary — those run against production AS
# IS)
NEEDS_GPU=0
for _p in parity candidate kvqual kvqual4 throughput kvqual4P throughputP knobs duel confirm depth cliff prefill rung v1310val v140val v141val v142val v143val v144val cardbattery sharequal hostcacheval pcs6val v149val v149perf v149store giant4val v150val knobs2 graphsqual v151val packval chunk4096 opval qkvval mul1val; do
  want "$_p" && NEEDS_GPU=1
done

# ---------------------------------------------------------------------------
# shared helpers
# ---------------------------------------------------------------------------
prod_running() {   # the PROMOTED production up here and on the worker? (round 138: the name-shared
                   # testing stack is glm53-native-tf-test (the -test suffix,
                   # the round-138 fix) — never
                   # trips this; the round-139 (user) directive retired the old
                   # tip recipe — the
                   # baseline arm of a duel is THIS repo's own config on the
                   # testing stack's own
                   # name, also never trips this)
  docker ps --format '{{.Names}}' | grep -qx '^glm53-native-tf$' && return 0
  ssh -o BatchMode=yes -o ConnectTimeout=5 "$WORKER" \
    'docker ps --format "{{.Names}}" | grep -qx "^glm53-native-tf$"' \
      2>/dev/null && return 0
  return 1
}

restart() {        # restart the testing stack with env pairs: restart K=V ...
  local kv rc=0
  if prod_running; then die "production (glm53-native-tf) is running — stop it first; this script never touches it"; fi
  log "restarting the testing stack (${*:-defaults})"
  local ST0=$(date +%s)
  ./scripts/stop.sh < /dev/null >/dev/null 2>&1 || true
  log "the stop: $(( $(date +%s) - ST0 )) s"
  if [[ $# -gt 0 ]]; then env "$@" ./scripts/start.sh < /dev/null >>"$LOG" 2>&1 || rc=$?
  else ./scripts/start.sh < /dev/null >>"$LOG" 2>&1 || rc=$?; fi
  log "serving: $(serve_line)"
  log "$(roce_state)"
  # propagate start.sh's exit code even when called in an if-context (set -e is
  # suppressed there) — refusals stay visible for any admission probe
  return $rc
}

restart_fb() {     # restart with PARALLEL=4, falling back to PARALLEL=2 on refusal
  local retry=() kv
  if restart "$@"; then return 0; fi
  log "start failed — retrying with PARALLEL=2"
  for kv in "$@"; do [[ "$kv" == PARALLEL=* ]] || retry+=("$kv"); done
  restart "${retry[@]}" PARALLEL=2
}

roce_state() {     # did the RoCE gather come up on this launch?
  if docker logs "$CONTAINER_NAME" 2>&1 | grep -q \
    "VerbsUnavailable\|NCCL carries every gather"; then
    echo "RoCE DOWN (fallback warning present)"
  elif docker logs "$CONTAINER_NAME" 2>&1 | grep -q "RoCE all-gather"; then
    echo "RoCE up: $(docker logs "$CONTAINER_NAME" 2>&1 | grep -m1 'RoCE all-gather' | sed 's/^info: //')"
  else
    echo "RoCE: no gather lines in the log"
  fi
}

# The duel's five-probe arm, shared by the duel phase and the session phases
# (prof4/top4) so every instrument reads the same way everywhere.
DUEL_PROMPT="Write a 300-word technical summary of a harbor crane's"
DUEL_PROMPT+=" maintenance cycle. Do not use any formatting."

duel_arm() {   # $1 engine tag ("prod"|"ours"|<cell>), $2 the model id to address
  local tag="$1" model="$2" H
  H="http://127.0.0.1:$PORT"
  # the probe set, generated once per tag
  SERVED_MODEL="$model" PROMPT="$DUEL_PROMPT" FILL_WORDS="$FILL_WORDS" python3 - "$OUT" "$tag" <<'PYEOF'
import json, os, sys
out, tag, prompt = sys.argv[1], sys.argv[2], os.environ["PROMPT"]
model = os.environ["SERVED_MODEL"]
base = {"model": model, "temperature": 0}
for d in (0, 4096, 8192):
    if d == 0:
        body = dict(base, messages=[{"role": "user", "content": prompt}])
    else:
        words = os.environ["FILL_WORDS"].split(); n = d // 4
        fill = " ".join(w if i % 11 == 0 else w + f"-{i % 89}" for i, w in
                        ((i, words[i % len(words)]) for i in range(n)))
        body = dict(base, messages=[{"role": "user", "content": fill + "\n\n" + prompt}])
    json.dump(dict(body, max_tokens=2048), open(f"{out}/duel-{tag}-d{d}-2048.json", "w"))
    json.dump(dict(body, max_tokens=1),   open(f"{out}/duel-{tag}-d{d}-1.json", "w"))
PYEOF
    curl -s -m 10 "$H/health" > "$OUT/duel-$tag-health-before.json" || true
    # instrument 1+5: the solo twins (twice — stability), then c2 and c4
    # concurrently
    for r in a b; do
      S=$(date +%s.%N)
      curl -s -m 300 "$H/v1/chat/completions" -H 'Content-Type: application/json' \
        --data @"$OUT/duel-$tag-d0-2048.json" > "$OUT/duel-$tag-solo-$r.json" \
          || true
      E=$(date +%s.%N); echo "$r $S $E" >> "$OUT/duel-$tag-walls.txt"
    done
    for c in 2 4; do
      S=$(date +%s.%N)
      for i in $(seq 1 "$c"); do { curl -s -m 300 "$H/v1/chat/completions" -H 'Content-Type: application/json' \
        --data @"$OUT/duel-$tag-d0-2048.json" > "$OUT/duel-$tag-c$c-$i.json" || true; } & done; wait
      E=$(date +%s.%N); echo "c$c $S $E" >> "$OUT/duel-$tag-walls.txt"
    done
    # instrument 2: the streamed twin (per-chunk rhythm)
    SERVED_MODEL="$model" python3 - "$OUT" "$tag" "$H" "$DUEL_PROMPT" <<'PYEOF'
import json, os, sys, time, urllib.request
out, tag, url, prompt = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
body = json.load(open(f"{out}/duel-{tag}-d0-2048.json")); body["stream"] = True
req = urllib.request.Request(url + "/v1/chat/completions",
                             data=json.dumps(body).encode(),
                             headers={"Content-Type": "application/json",
                                      **({"Authorization": "Bearer "
                                          + os.environ["TF_API_KEY"]}
                                         if os.environ.get("TF_API_KEY")
                                         else {})})
t0 = time.monotonic(); gaps = []; prev = None; first = None
try:
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            s = line.strip()
            if not s.startswith(b"data:") or s == b"data: [DONE]":
                continue
            now = time.monotonic()
            if prev is None: first = now - t0
            else: gaps.append(now - prev)
            prev = now
except Exception as e:
    print(f"- duel-{tag} stream failed: {e}"); raise SystemExit(0)
gaps.sort()
pick = lambda p: gaps[min(len(gaps) - 1, int(len(gaps) * p))] if gaps else 0
json.dump({"chunks": len(gaps) + 1, "first_chunk_ms": (first or 0) * 1000,
           "mean_itl_ms": sum(gaps) / len(gaps) * 1000 if gaps else 0,
           "p50_itl_ms": pick(.5) * 1000, "p95_itl_ms": pick(.95) * 1000},
          open(f"{out}/duel-{tag}-itl.json", "w"))
PYEOF
    # instrument 3: the prefill slope (max_tokens=1, three depths)
    for d in 0 4096 8192; do
      S=$(date +%s.%N)
      curl -s -m 300 "$H/v1/chat/completions" -H 'Content-Type: application/json' \
        --data @"$OUT/duel-$tag-d$d-1.json" > "$OUT/duel-$tag-prefill-$d.json" \
          || true
      E=$(date +%s.%N); echo "p$d $S $E" >> "$OUT/duel-$tag-walls.txt"
    done
    curl -s -m 10 "$H/health" > "$OUT/duel-$tag-health-after.json" || true
    # the receipt block for this engine
    python3 - "$OUT" "$tag" >> "$P" <<'PYEOF'
import glob, json, sys
out, tag = sys.argv[1], sys.argv[2]
walls = {}
for line in open(f"{out}/duel-{tag}-walls.txt"):
    k, s, e = line.split(); walls[k] = float(e) - float(s)
rates = []
for r in ("a", "b"):
    try:
        d = json.load(open(f"{out}/duel-{tag}-solo-{r}.json"))
        rates.append(d["usage"]["completion_tokens"] / walls[r])
    except Exception: pass
if len(rates) == 2:
    print("- solo decode: %.1f / %.1f t/s (stability Δ %.1f%%)" % (rates[0], rates[1], abs(rates[0]-rates[1])/max(rates)*100))
for c in (2, 4):
    try:
        tot = sum(json.load(open(f))["usage"]["completion_tokens"]
                  for f in glob.glob(f"{out}/duel-{tag}-c{c}-*.json"))
        print("- c%d aggregate: %.1f t/s" % (c, tot / walls[f"c{c}"]))
    except Exception: pass
try:
    itl = json.load(open(f"{out}/duel-{tag}-itl.json"))
    print("- ITL per chunk: mean %.1f ms, p50 %.1f, p95 %.1f (%d chunks, first %.0f ms)" % (
        itl["mean_itl_ms"], itl["p50_itl_ms"], itl["p95_itl_ms"], itl["chunks"], itl["first_chunk_ms"]))
except Exception: pass
tt = {}
for d in (0, 4096, 8192):
    tt[d] = walls.get(f"p{d}", 0) * 1000
if all(tt.values()):
    print("- TTFT (max_tokens=1): d0 %.0f ms; d4096 %.0f; d8192 %.0f → slope %.3f ms/token, fixed overhead %.0f ms" % (
        tt[0], tt[4096], tt[8192], (tt[8192]-tt[0])/8192, tt[0]))
try:
    b = json.load(open(f"{out}/duel-{tag}-health-before.json")); a = json.load(open(f"{out}/duel-{tag}-health-after.json"))
    for k in ("drafted", "accepted", "rounds"):
        if isinstance(b, dict) and isinstance(a, dict) and k in b and k in a:
            d = a.get(k, 0) - b.get(k, 0)
            if d: print("- %s Δ: %d" % (k, d))
except Exception: pass
PYEOF
}

c4_reprobe() {     # $1 tag: 4 fresh concurrent 2048-token generations on the d0 body;
                   # prints the aggregate and leaves the engine's last 64-call
                   # prof
                   # window = this probe, so a following prof-line extraction
                   # reads c4
  local tag="$1" S E
  [[ -s "$OUT/duel-$tag-d0-2048.json" ]] || { echo "- c4 re-probe skipped: $OUT/duel-$tag-d0-2048.json missing (the duel arm did not run under this tag)"; return 0; }
  S=$(date +%s.%N)
  for i in 1 2 3 4; do { curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' --data @"$OUT/duel-$tag-d0-2048.json" \
    > "$OUT/duel-$tag-c4b-$i.json" || true; } & done
  wait
  E=$(date +%s.%N)
  python3 - "$S" "$E" "$OUT" "$tag" <<'PYEOF'
import glob, json, sys
s, e, out, tag = float(sys.argv[1]), float(sys.argv[2]), sys.argv[3], sys.argv[4]
tot = sum(json.load(open(f))["usage"]["completion_tokens"] for f in glob.glob(f"{out}/duel-{tag}-c4b-*.json"))
print("- c4 re-probe (fresh, so the prof window below is this probe): %.1f t/s aggregate" % (tot / (e - s)))
PYEOF
}

clock_mhz() {      # delivered CPU clock (MaTeZZ's acpi_cppc probe), 0 if unreadable
  local host="$1" out snippet
  snippet=$(cat <<'EOF'
f=/sys/devices/system/cpu/cpu5/acpi_cppc/feedback_ctrs
[[ -e $f ]] || { echo 0; exit 0; }
taskset -c 5 timeout 4 sh -c 'while :; do :; done' &
sleep 1; a=$(cat "$f"); sleep 2; b=$(cat "$f"); wait
echo "$a $b" | tr -d 'a-z:' | awk '{m=int(1000*($4-$2)/($3-$1)); print (m>100 && m<6000)?m:0}'
EOF
)
  if [[ "$host" == local ]]; then out=$(bash -c "$snippet" 2>/dev/null) || out=0
  # bash -s reads the snippet from STDIN — `ssh host bash -c "$snippet"` lets the
  # remote shell word-split it: its second line ran standalone with $f unset and
  # echoed 0 (the worker's eternal zero, solved round 132 cont. 29)
  else out=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$host" bash -s <<<"$snippet" 2>/dev/null) || out=0; fi
  echo "${out:-0}"
}

serve_line() {     # the sm_121 admission line of the running server, verbatim
  docker logs "$CONTAINER_NAME" 2>&1 | grep -m1 "CUDA sm_121" || echo \
    "(no server line)"
}

bench_cell() {     # the fixed matrix bench options against the running server
                   # (the base URL is the testing port, unconditionally — the
                   # metrics-port lock at the script's start is the one guard)
  local label="$1" dest="$2" rc=0
  mkdir -p "$dest"
  # --hardmode (user, round 132): hardmode is THE quality instrument and it
  # INCLUDES
  # the standard batch — the plain 69-scenario run is retired; scores never
  # cross-compare
  # --parallel 2 is the BENCH HARNESS's scenario concurrency (tool-eval-bench's
  # own
  # option, user round 139 cont. 10) — two scenarios in flight against the
  # serve, so
  # two separate contexts coexist in the KV pool: a cross-spill probe. It is NOT
  # the
  # serve's PARALLEL= lanes (config.sh — the engine's stream count; the gates
  # restart
  # with PARALLEL=4). The two stack: 2 bench scenarios × 4 server lanes.
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    --format openai \
    --tokenizer "$MODEL_ID" \
    --seed 42 --perf --hardmode --parallel 2 --timeout 240 --no-live \
    --label "$label" --output-dir "$dest" --json-file "$dest/result.json" \
    2>&1 | tee "$dest/bench.log" | tail -20 || rc=$?
  # a non-zero bench exit must not kill the campaign (set -e) — record it and
  # move on
  [[ $rc -ne 0 ]] && echo \
    "- NOTE: bench exited $rc (its receipts may still be complete)" || true
  return 0
}

chat() {           # one chat completion; $1 = request file, optional $2 = curl timeout
  curl -s -m "${2:-900}" "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' --data @"$1"
}

bench_perf() {     # $1 label, $2 dest, $3 client parallel (default 4) — the matrix's
                   # quick perf mode (--perf-only: llama-benchy pp/tg, minutes per cell).
                   # Prints a short live tail, then the saved report's results table.
  local label="$1" dest="$2" clients="${3:-4}" report rc=0
  mkdir -p "$dest"
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    --format openai \
    --tokenizer "$MODEL_ID" \
    --seed 42 --perf --perf-only --parallel "$clients" --timeout 240 --no-live \
    --label "$label" --output-dir "$dest" --json-file "$dest/result.json" \
    2>&1 | tee "$dest/bench.log" | tail -4 || rc=$?
  # a non-zero bench exit must not kill the campaign (set -e) — record it and
  # move on
  [[ $rc -ne 0 ]] && echo \
    "- NOTE: bench exited $rc (its report may still be complete)" || true
  report=$(ls -t "$dest"/2026/*/*--*.md "$dest"/2026/*/*/*--*.md 2>/dev/null | \
    head -1) || true
  if [[ -n "${report:-}" ]]; then sed -n '/^| Test/,/^$/p' "$report" || true; fi
  return 0
}

sha_msg() {        # sha256 of the whole response message, canonical JSON (raw-file sha on parse failure)
  python3 -c '
import hashlib, json, sys
raw = open(sys.argv[1], "rb").read()
try:
    m = json.loads(raw)
    print(hashlib.sha256(json.dumps(m, sort_keys=True).encode()).hexdigest())
except Exception:
    print(hashlib.sha256(raw).hexdigest())
' "$1"
}

content_of() {
  python3 -c '
import json, sys
try:
    m = json.load(open(sys.argv[1]))
    print(m["choices"][0]["message"].get("content") or "")
except Exception:
    print("")
' "$1"
}

content_sha() {    # sha256 of the normalized CONTENT text (whitespace-folded, reasoning excluded).
                   # The native engine is byte-level nondeterministic at greedy
                   # (2026-10-23 receipt:
                   # g1 raw shas differ while content matches), so the §2 gates
                   # bind on content,
                   # with raw-sha equality recorded as a bonus line when it
                   # holds.
  python3 -c '
import hashlib, json, re, sys
try:
    m = json.load(open(sys.argv[1]))
    c = m["choices"][0]["message"].get("content") or ""
except Exception:
    c = ""
print(hashlib.sha256(re.sub(r"\s+", " ", c).strip().encode()).hexdigest())
' "$1"
}

req_file() {       # $1 dest, $2 prompt text, rest: extra curl body fields as JSON obj
  local dest="$1" prompt="$2" extra="${3:-}"
  SERVED_MODEL="$SERVED_NAME" MSG_PROMPT="$prompt" MSG_EXTRA="$extra" python3 - "$dest" <<'EOF'
import json, os, sys
body = {
    "model": os.environ["SERVED_MODEL"],
    "messages": [{"role": "user", "content": os.environ["MSG_PROMPT"]}],
    "temperature": 0, "max_tokens": 512,
}
if os.environ["MSG_EXTRA"]:
    body.update(json.loads(os.environ["MSG_EXTRA"]))
json.dump(body, open(sys.argv[1], "w"))
EOF
}

# A seeded filler that tokenizes ~4 chars/token without the degenerate-repeat
# trap.
FILL_WORDS="harbor lantern gravel meadow tideline quarry bramble inkwell thicket ferry
cistern gable linden sluice cobble rafter minnow heather bracken cellars
windlass tarn larch furrow beck gantry lintel osier marl culvert"

filler_words() {  # $1 = approximate token count -> N words on stdout
  python3 - "$1" "$FILL_WORDS" <<'EOF'
import random, sys
n, words = int(sys.argv[1]), sys.argv[2].split()
random.seed(1234)
out = []
for i in range(n):
    w = words[i % len(words)]
    out.append(f"{w}{i%97}" if i % 11 == 0 else w)
print(" ".join(out))
EOF
}

# ---------------------------------------------------------------------------
# phase: preflight
# ---------------------------------------------------------------------------
if want preflight && ! phase_done preflight; then
  log "=== preflight"
  P="$OUT/00-preflight.md"; : > "$P"
  # preflight demands the stop only when GPU phases are selected. Round 138: the
  # stop itself is
  # the window wrapper's job (autonomous-window.sh stops the PROMOTED production
  # through the
  # production repo's own scripts before the block runs) — the block never stops
  # production
  # itself; if production is still up here, the wrapper's stop failed and the
  # GPU phases must
  # not start.
  if prod_running && [[ "$NEEDS_GPU" == 1 ]]; then
    log "PRODUCTION IS STILL RUNNING — the window wrapper's stop failed (or a" \
      "no-window run): the GPU phases will not start"
    prod_running && die "production still running — the GPU phases will not start; the window wrapper owns the stop"
  elif prod_running; then
    log "production is up — read-only phases only (reference); no restarts" \
      "selected"
  fi
  prod_running && [[ "$NEEDS_GPU" == 1 ]] && die \
    "production still running — this script will not continue"
  {
    echo "# preflight $RUN_ID"
    echo "- prepared marker: $(cat "$STATE_DIR/prepared" 2>/dev/null || echo MISSING)"
    echo "- head clocks delivered: $(clock_mhz local) MHz (healthy X925 ~3900, floor ~1378)"
    echo "- worker clocks delivered: $(clock_mhz "$WORKER") MHz"
    echo "- head RoCE devices: $(ibdev2netdev 2>/dev/null | head -4 | tr '\n' '; ' || echo 'ibdev2netdev missing')"
    echo "- NCCL_IB_HCA: ${NCCL_IB_HCA:-<empty>}"
    echo "- disk free head: $(df -BG /home | awk 'NR==2{print $4}')"
  } >> "$P"
  [[ -n "${NCCL_IB_HCA:-}" ]] || log \
    "WARNING: NCCL_IB_HCA empty — the RoCE gather will not come up"
  touch "$OUT/.preflight.done"
fi

# ---------------------------------------------------------------------------
# phase: reference (production's output capture; read-only, one request)
# ---------------------------------------------------------------------------
REF_PROMPT="List the first eight prime numbers in order, comma separated, then"
REF_PROMPT+=" state the sum."
if want reference && ! phase_done reference; then
  log "=== reference"
  P="$OUT/01-reference.md"; : > "$P"
  if prod_running; then
    req_file "$OUT/ref-req.json" "$REF_PROMPT"
    if curl -s -m 120 "http://127.0.0.1:$PROD_PORT/v1/chat/completions" \
         -H 'Content-Type: application/json' --data @"$OUT/ref-req.json" \
         > "$OUT/reference-prod.json"; then
      {
        echo "# production reference (the promoted native production, read-only single request)"
        echo "- sha256: $(sha_msg "$OUT/reference-prod.json")"
        echo \
          '- content: '"$(content_of "$OUT/reference-prod.json" | head -c 400)"
      } >> "$P"
      log "production reference captured"
    else
      echo "# production reference: request failed (production up but not answering?)" >> "$P"
    fi
  else
    echo "# production reference: production was not running at campaign start — skipped" >> "$P"
    log \
      "production not up; reference skipped (comparisons will be internal only)"
  fi
  touch "$OUT/.reference.done"
fi

# (the prodqual phase RETIRED round 132 (user): ALL quality/perf metrics run on
# the
# clean testing port 8001 — never against the live production on 8000 (it
# negates the
# testing environment), so there is nothing this phase can measure in place. The
# production-vs-us instrument is the DUEL: production started FOR TESTING on
# 8001
# (the intent-keyed port), the five direct instruments, both engines on 8001.)

# ---------------------------------------------------------------------------
# phase: parity + candidate (the bench cells; restart with admission fallback)
# ---------------------------------------------------------------------------
run_cell() {       # $1 label, $2.. env pairs; PARALLEL=4 first, fallback 2
  local label="$1"; shift
  local P="$OUT/$label.md"; : > "$P"
  log "=== cell $label: restart (parallel 4, fallback 2)"
  if ! restart_fb "$@"; then
    echo "# $label: server refused to start at parallel 4 and 2" >> "$P"; \
      return 1; fi
  echo "# $label" >> "$P"; echo "- server: $(serve_line)" >> "$P"; echo \
    "- $(roce_state)" >> "$P"
  log "bench: $label"
  bench_cell "$label" "$OUT/$label" >> "$P" 2>&1
  grep -A11 "^| Test" "$OUT/$label"/2026/*/*--*.md \
    "$OUT/$label"/2026/*/*/*--*.md 2>/dev/null | head -13 >> "$P" || true
}

if want parity && ! phase_done parity; then
  run_cell parity DENSE_BITS=8 HEAD_BITS=8 KV_CACHE=fp8 CONTEXT=524288 \
    PARALLEL=4
  touch "$OUT/.parity.done"
fi

if want candidate && ! phase_done candidate; then
  run_cell dense4fp8 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    PARALLEL=4
  touch "$OUT/.candidate.done"
fi

# ---------------------------------------------------------------------------
# VALIDATION §2 gates, content form — shared by kvqual (dense8) and kvqual4
# (dense4fp8)
# ---------------------------------------------------------------------------
run_gates() {      # $1 tag (receipt file prefix), then the gated config's
                   # env pairs; leading --no-restart skips the FIRST restart
                   # (sharequal verifies its copy-out env itself, then the
                   # gates ride the verified server) — and EVERY internal
                   # restart (g2's DRAFTS=0 arm, g3's fresh arm) RE-APPLIES
                   # the caller's pairs: the round-202-cont-13 void ran the
                   # gates' restarts BARE and the #5679 knobs + TF_KV_SHARE
                   # fell off mid-phase (g2/g3 measured a different engine
                   # than part 1 served).
  local tag="$1"; shift
  local skip=0
  if [[ "${1:-}" == "--no-restart" ]]; then skip=1; shift; fi
  local GATES_CFG=("$@")
  if [[ $skip == 0 ]] && ! restart_fb "$@" PARALLEL=4; then
    echo "- SKIP: server refused to start for the gate config" >> "$P"
    return 1
  fi

  # g1 determinism: the same greedy probe twice — content is the gate, raw bytes are the FYI
  req_file "$OUT/g-$tag-req.json" "$REF_PROMPT"
  chat "$OUT/g-$tag-req.json" > "$OUT/g-$tag-1a.json"; chat "$OUT/g-$tag-req.json" > "$OUT/g-$tag-1b.json"
  local CA CB BA BB
  CA=$(content_sha "$OUT/g-$tag-1a.json"); CB=$(content_sha "$OUT/g-$tag-1b.json")
  BA=$(sha_msg "$OUT/g-$tag-1a.json"); BB=$(sha_msg "$OUT/g-$tag-1b.json")
  if [[ "$CA" != "$CB" ]]; then
    echo "- FAIL g1 determinism: greedy CONTENT differs across two runs on the same server" >> "$P"
  elif [[ "$BA" == "$BB" ]]; then
    echo "- PASS g1 determinism: two greedy runs byte-identical" >> "$P"
  else
    echo "- PASS g1 determinism (content): two greedy runs identical in content; raw bytes differ" >> "$P"
    echo "  (byte-level engine nondeterminism — reasoning/metadata bytes; the 0.6.x Python engine was byte-stable, the native one is not)" >> "$P"
  fi

  # g2 drafted = plain (the 0.6.x guarantee, in its semantic form: content, not bytes)
  cp "$OUT/g-$tag-1a.json" "$OUT/g-$tag-2-drafted.json"  # drafted arm = captured with DFlash2 on (g1 server)
  if ! restart "${GATES_CFG[@]}" DRAFTS=0; then
    echo "- SKIP g2 drafted=plain: server refused to start with DRAFTS=0" >> "$P"
    return 1
  fi
  chat "$OUT/g-$tag-req.json" > "$OUT/g-$tag-2-plain.json"
  if [[ "$(content_sha "$OUT/g-$tag-2-drafted.json")" == "$(content_sha "$OUT/g-$tag-2-plain.json")" ]]; then
    echo "- PASS g2 drafted=plain (content): DFlash2-drafted and --no-drafts greedy outputs identical" >> "$P"
    [[ "$(sha_msg "$OUT/g-$tag-2-drafted.json")" != "$(sha_msg "$OUT/g-$tag-2-plain.json")" ]] && \
      echo "  (raw bytes differ — that is the g1 byte-level nondeterminism, not the drafter)" >> "$P"
  else
    echo "- FAIL g2 drafted=plain: CONTENT differs between drafted and plain" >> "$P"
    diff <(content_of "$OUT/g-$tag-2-drafted.json") <(content_of "$OUT/g-$tag-2-plain.json") | head -5 >> "$P" || true
  fi

  # g3 resumed = fresh (the prompt cache's snap hooks) — the SAME 3-message conversation
  # sent twice: arm 1 computes every token (cold cache, just restarted), arm 2
  # is a full
  # prefix-cache hit. The 0.6.x gate, in its semantic form. (The first
  # campaign's version
  # wrongly compared two DIFFERENT prompts — turn 2 alone vs turn 1+2 —
  # unrunnable by design.)
  GATES_CFG+=("${CD_PAIRS[@]}" DRAFTS="${MUL1_DRAFTS:-1}")
  if ! restart_fb "${GATES_CFG[@]}"; then
    echo "- SKIP g3 resumed=fresh: server refused to start" >> "$P"
    return 1
  fi
  # MUL1_G3_DELAY: pause before the gate request — the g3 serve's first
  # chat fires while its boot smoke's last window releases; a delay
  # discriminates the smoke race from the 4th-boot-accumulation class.
  if [[ "${MUL1_G3_DELAY:-0}" != 0 ]]; then
    echo "- the g3 arm: ${MUL1_G3_DELAY}s before the first chat" \
      "(the smoke race)" >> "$P"
    sleep "$MUL1_G3_DELAY"
  fi
  local T1 T2 R1 A B
  T1="Remember these three codes: alpha-7391, bravo-2250, charlie-8118. Reply"
  T1+=" with exactly: codes noted."
  T2="What were the three codes? Answer with just the three codes, comma"
  T2+=" separated."
  SERVED_MODEL="$SERVED_NAME" T1="$T1" python3 - "$OUT" "$tag" <<'EOF'
import json, os, sys
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user", "content": os.environ["T1"]}],
           "temperature": 0, "max_tokens": 1024}, open(f"{sys.argv[1]}/g-{sys.argv[2]}-3-turn1.json", "w"))
EOF
  chat "$OUT/g-$tag-3-turn1.json" > "$OUT/g-$tag-3-turn1-resp.json"
  R1=$(content_of "$OUT/g-$tag-3-turn1-resp.json")
  SERVED_MODEL="$SERVED_NAME" T1="$T1" T2="$T2" R1="$R1" python3 - "$OUT" "$tag" <<'EOF'
import json, os, sys
msgs = [{"role": "user", "content": os.environ["T1"]},
        {"role": "assistant", "content": os.environ["R1"]},
        {"role": "user", "content": os.environ["T2"]}]
json.dump({"model": os.environ["SERVED_MODEL"], "messages": msgs,
           "temperature": 0, "max_tokens": 1024}, open(f"{sys.argv[1]}/g-{sys.argv[2]}-3-conv.json", "w"))
EOF
  chat "$OUT/g-$tag-3-conv.json" > "$OUT/g-$tag-3-computed.json"
  chat "$OUT/g-$tag-3-conv.json" > "$OUT/g-$tag-3-cached.json"
  A=$(content_of "$OUT/g-$tag-3-computed.json"); B=$(content_of \
    "$OUT/g-$tag-3-cached.json")
  if [[ "$A" == "$B" && -n "$A" ]]; then
    echo "- PASS g3 resumed=fresh (content): cache-hit reply identical to the computed reply (answer: $(echo "$A" | head -c 60))" >> "$P"
  else
    echo "- FAIL g3 resumed=fresh: computed='$A' cached='$B'" >> "$P"
  fi
  for arm in computed cached; do
    python3 - "$OUT/g-$tag-3-$arm.json" "$arm" >> "$P" <<'EOF'
import json, sys
try:
    u = json.load(open(sys.argv[1]))["usage"]
    print("- g3 %s arm: cached_tokens=%s" % (sys.argv[2],
          (u.get("prompt_tokens_details") or {}).get("cached_tokens")))
except Exception:
    pass
EOF
  done

  # g4 concurrent = solo (content form)
  chat "$OUT/g-$tag-req.json" > "$OUT/g-$tag-4-solo.json"
  for i in 1 2 3 4; do { chat "$OUT/g-$tag-req.json" > "$OUT/g-$tag-4-c$i.json" || true; } & done; wait
  local S OK BYTES i
  S=$(content_sha "$OUT/g-$tag-4-solo.json"); OK=1; BYTES=0
  for i in 1 2 3 4; do
    [[ "$(content_sha "$OUT/g-$tag-4-c$i.json")" == "$S" ]] || OK=0
    [[ "$(sha_msg "$OUT/g-$tag-4-c$i.json")" == \
      "$(sha_msg "$OUT/g-$tag-4-solo.json")" ]] || BYTES=$((BYTES+1))
  done
  if [[ "$OK" == 1 ]]; then
    echo "- PASS g4 concurrent=solo (content): all 4 concurrent outputs identical in content to solo" >> "$P"
    [[ "$BYTES" -gt 0 ]] && echo \
      "  ($BYTES/4 differ in raw bytes — the g1 byte-level nondeterminism)" >> \
      "$P"
  else
    echo "- FAIL g4 concurrent=solo: at least one concurrent output differs in CONTENT from solo" >> "$P"
  fi

  # g5 sampled determinism (seeded, twice)
  SERVED_MODEL="$SERVED_NAME" python3 - "$OUT" "$tag" <<'EOF'
import json, os, sys
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user", "content": "List the first eight prime numbers in order, comma separated, then state the sum."}],
           "temperature": 0.7, "top_p": 0.95, "seed": 42, "max_tokens": 512},
          open(f"{sys.argv[1]}/g-{sys.argv[2]}-5-req.json", "w"))
EOF
  chat "$OUT/g-$tag-5-req.json" > "$OUT/g-$tag-5a.json"; chat \
    "$OUT/g-$tag-5-req.json" > "$OUT/g-$tag-5b.json"
  if [[ "$(sha_msg "$OUT/g-$tag-5a.json")" == \
    "$(sha_msg "$OUT/g-$tag-5b.json")" ]]; then
    echo "- PASS g5 sampled determinism: seeded sample byte-identical across two runs" >> "$P"
  elif [[ "$(content_sha "$OUT/g-$tag-5a.json")" == \
    "$(content_sha "$OUT/g-$tag-5b.json")" ]]; then
    echo "- NOTE g5 sampled determinism: seeded samples identical in content, raw bytes differ" >> "$P"
  else
    echo "- NOTE g5 sampled determinism: seeded samples differ (sampling is not seed-reproducible on this engine; recorded, not gating)" >> "$P"
  fi
}

# phase: kvqual — the gates on dense8+fp8 KV at the 512K window
# ---------------------------------------------------------------------------
if want kvqual && ! phase_done kvqual; then
  log "=== kvqual (dense8)"
  P="$OUT/03-kvqual.md"; : > "$P"
  echo "# kvqual (VALIDATION §2 on fp8 KV, dense8, 512K window; content-form gates — the native engine is byte-nondeterministic, see g1)" >> "$P"
  if run_gates dense8 DENSE_BITS=8 HEAD_BITS=8 KV_CACHE=fp8 CONTEXT=524288; then
    touch "$OUT/.kvqual.done"
  else
    echo "- kvqual incomplete (a restart was refused) — rerun this phase" >> \
      "$P"
  fi
fi

# phase: kvqual4 — the same gates on the ladder candidate dense4fp8
# ---------------------------------------------------------------------------
if want kvqual4 && ! phase_done kvqual4; then
  log "=== kvqual4 (dense4fp8)"
  P="$OUT/03b-kvqual4.md"; : > "$P"
  echo "# kvqual4 (VALIDATION §2 on fp8 KV, DENSE_BITS=4, 512K window; the ladder candidate's own gates)" >> "$P"
  if run_gates dense4fp8 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288; \
    then
    touch "$OUT/.kvqual4.done"
  else
    echo "- kvqual4 incomplete (a restart was refused) — rerun this phase" >> \
      "$P"
  fi
fi

# phase: throughput — the perf-only bench (llama-benchy pp/tg) for both fp8
# cells at 512K.
# The first campaign's bench call accidentally ran the full tool-eval (quality
# 92) —
# this phase collects the speed tables those receipts lack.
# ---------------------------------------------------------------------------
if want throughput && ! phase_done throughput; then
  log "=== throughput (perf-only: parity + dense4fp8 at 512K)"
  P="$OUT/03c-throughput.md"; : > "$P"
  echo "# throughput (perf-only bench, 512K window, fp8 KV)" >> "$P"
  if restart_fb DENSE_BITS=8 HEAD_BITS=8 KV_CACHE=fp8 CONTEXT=524288 \
    PARALLEL=4; then
    echo "## parity (dense8+fp8)" >> "$P"; echo "- server: $(serve_line)" >> \
      "$P"
    bench_perf parity "$OUT/parity-perf" 4 >> "$P"
  else
    echo "- parity config refused to start" >> "$P"
  fi
  if restart_fb DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 TF_KV_PAGES=off; then
    echo "## dense4fp8" >> "$P"; echo "- server: $(serve_line)" >> "$P"
    bench_perf dense4fp8 "$OUT/dense4fp8-perf" 4 >> "$P"
  else
    echo "- dense4fp8 config refused to start" >> "$P"
  fi
  touch "$OUT/.throughput.done"
fi


# ---------------------------------------------------------------------------
# phase: kvqual4P — VALIDATION §2 gates on PAGED GLM KV (the #1163/#1211
# branch):
# dense4bf16 at the 512K window, TF_KV_PAGES=on, KV_CACHE unset (bf16 is the
# only
# paged path — the engine exits on fp8 KV × paging, 87e4417e receipt,
# campaign-20261023-165319). First a NO-PAGING control at the same window so the
# receipt answers "would it admit anyway": window-mode bf16 holds ~6.3 GiB per
# stream, so PARALLEL=4 should refuse (~2 streams fit); paging allocates 512-row
# pages on demand, so gate-short prompts may admit 4.
# ---------------------------------------------------------------------------
if want kvqual4P && ! phase_done kvqual4P; then
  log "=== kvqual4P (paged dense4bf16)"
  P="$OUT/05a-kvqual4P.md"; : > "$P"
  echo "# kvqual4P (VALIDATION §2 on PAGED bf16 KV, DENSE_BITS=4, 512K window; TF_KV_PAGES=on)" >> "$P"
  if restart DENSE_BITS=4 HEAD_BITS=4 CONTEXT=524288 PARALLEL=4; then
    echo "- window-mode control (no TF_KV_PAGES): bf16 KV admitted PARALLEL=4 at 512K (the expected refusal did NOT happen — recorded)" >> "$P"
  else
    echo "- window-mode control (no TF_KV_PAGES): bf16 at 512K refused PARALLEL=4 — the window arithmetic holds; paging is the only route to parity" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 | tail -2 >> "$P"
  fi
  if run_gates dense4bf16P DENSE_BITS=4 HEAD_BITS=4 CONTEXT=524288 \
    TF_KV_PAGES=on; then
    touch "$OUT/.kvqual4P.done"
  else
    echo "- kvqual4P incomplete (a restart was refused) — rerun this phase" >> \
      "$P"
  fi
fi

# ---------------------------------------------------------------------------
# phase: throughputP — perf-only bench on PAGED bf16 KV (dense4, 512K window):
# the same packing as dense4fp8 with only the KV dtype+layout different, so the
# tables compare directly against the fp8-window receipts in
# TOOL_EVAL_TESTING.md.
# ---------------------------------------------------------------------------
if want throughputP && ! phase_done throughputP; then
  log "=== throughputP (perf-only: paged dense4bf16 at 512K)"
  P="$OUT/05b-throughputP.md"; : > "$P"
  echo "# throughputP (perf-only bench, 512K window, PAGED bf16 KV, DENSE_BITS=4)" >> "$P"
  if restart_fb DENSE_BITS=4 HEAD_BITS=4 CONTEXT=524288 TF_KV_PAGES=on \
    PARALLEL=4; then
    echo "- server: $(serve_line)" >> "$P"; echo "- $(roce_state)" >> "$P"
    bench_perf "dense4bf16P" "$OUT/dense4bf16P" 4 >> "$P"
  else
    echo \
      "- dense4bf16P config refused to start (paged bf16 at 512K, PARALLEL=4)" \
      >> "$P"
  fi
  touch "$OUT/.throughputP.done"
fi

# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# phase: knobs — the untested TF_GLM_ decode/prefill knobs (2026-10-23 source
# scan of the pin): TF_GLM_DRAFT_CONFIDENCE (where a DFlash2 chain's chance
# product stops it, default 0.7 — the decode acceptance trade), TF_GLM_PROMPT_
# STEPS=0 (prompt passes run whole — no other stream's round between chunks),
# TF_GLM_OVERLAP_PIECES=6 (a prompt chunk's RoCE exchanges in 6 row pieces,
# default 3), TF_GLM_KDA_DECODE_WIDE=0 (KDA decode off the three-kernel chain).
# Each cell is a TIMED restart — the engine's own "loaded in Ns" line is the
# loading-time metric (the RETIRED Python recipe loaded in 93.7 s — kept for
# reference until the round-139 native-vs-native re-pair re-dates the pair; the
# promoted production boots in ~80 s; our restart walls run
# ~265 s — the load-nodraft cell isolates the drafter's share). Baseline: the
# dense4fp8 receipts (campaign-20261023-093827, and the 185520 A/B round).
# ---------------------------------------------------------------------------
if want knobs && ! phase_done knobs; then
  log "=== knobs (untested TF_GLM_ decode/prefill knobs, dense4fp8 @ 512K)"
  P="$OUT/06-knobs.md"; : > "$P"
  echo "# knobs (dense4fp8 + fp8 KV + 524288 x4; each cell = timed restart + bench matrix)" >> "$P"
  echo "- loading-time anchor: the retired Python recipe loaded in 93.7 s (kept for reference); the promoted production boots ~80 s; the native-vs-native re-pair re-dates this pair (round 139). Our restart walls run ~265 s" >> "$P"
  knob_cell() {   # $1 label, $2.. env pairs — timed restart, the engine's load line, bench
    local label="$1" S E loaded
    shift
    S=$(date +%s)
    if restart "$@"; then
      E=$(date +%s)
      loaded=$(docker logs "$CONTAINER_NAME" 2>&1 | { grep -oE "loaded in [0-9.]+s" || true; } | tail -1)
      echo "## $label — wall $((E-S)) s, engine ${loaded:-"(no loaded-in line)"}" >> "$P"
      echo "- server: $(serve_line)" >> "$P"; echo "- $(roce_state)" >> "$P"
      bench_perf "knob-$label" "$OUT/knob-$label" 4 >> "$P"
    else
      echo "## $label — refused to start" >> "$P"
      docker logs "$CONTAINER_NAME" 2>&1 | tail -2 >> "$P"
    fi
  }
  knob_cell conf055  DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 TF_GLM_DRAFT_CONFIDENCE=0.55
  knob_cell conf085  DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 TF_GLM_DRAFT_CONFIDENCE=0.85
  knob_cell steps0   DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 TF_GLM_PROMPT_STEPS=0
  knob_cell overlap6 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 TF_GLM_OVERLAP_PIECES=6
  knob_cell kdawide0 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 TF_GLM_KDA_DECODE_WIDE=0
  # the loading-time cells: the drafter's share of our ~265 s (packing share is read
  # off the engine's own lines; a bf16 cell is not expressible via env pairs —
  # an
  # unset would be needed, so packing is inferred from the engine's load lines)
  knob_cell load-nodraft DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    PARALLEL=4 DRAFTS=0
  touch "$OUT/.knobs.done"
fi

# ---------------------------------------------------------------------------
# phase: prof — TF_GLM_PROF=1: where a forward's GPU time goes. The engine's
# cuda_prof.zig sums CUDA-event sections per forward and logs averages every 64
# calls per draft-window profiler; probes at max_tokens 2048 generate ~78 calls
# per window, so every window reports. The concurrency question: our aggregate
# decode FALLS with streams (48.3 solo -> 41.3 c2 -> 38.7 c4 @d0) while
# production's RISES (51.6 -> 67.3 -> 60.5). Sections to watch: wall-vs-gpu per
# call (scheduling bubbles), gather_a/gather_b (RoCE), kda/mla (attention over
# depth), dense/router/routed (the MoE path), mtp (the drafter).
# ---------------------------------------------------------------------------
if want prof && ! phase_done prof; then
  log "=== prof (TF_GLM_PROF=1, the concurrency diagnosis)"
  P="$OUT/03e-prof.md"; : > "$P"
  echo "# prof (TF_GLM_PROF=1, dense4fp8 + fp8 KV + 524288, PARALLEL=4)" >> "$P"
  # the adopted mode rides (the round-204 lesson: the prof section
  # anatomy must describe the serve the receipts measure — the
  # GRAPHS adoption + the index-share drop are the standing config
  # since round 216)
  restart_fb DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
    TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 TF_GLM_PROF=1
  python3 - "$OUT" "$FILL_WORDS" <<'EOF'
import json, random, sys
words, seed = sys.argv[2].split(), 4242
for tag, depth in (("d0", 0), ("d4096", 4096)):
    random.seed(seed + depth)
    n = depth // 4
    body = " ".join(words[i % len(words)] + (f"-{i%89}" if i % 13 == 0 else "") for i in range(n))
    q = "Write a 300-word technical summary of a harbor crane's maintenance cycle. Do not use any formatting."
    prompt = q if depth == 0 else body + "\n\n" + q
    for variant in ("solo", "c4"):
        json.dump({"model": "GLM-5.3-Flash-EXL3",
                   "messages": [{"role": "user", "content": prompt}],
                   "temperature": 0, "max_tokens": 2048},
                  open(f"{sys.argv[1]}/prof-{variant}-{tag}-req.json", "w"))
EOF
  curl -s -m 10 "http://127.0.0.1:$PORT/health" > \
    "$OUT/prof-health-before.json" || true
  for variant in solo c4; do
    for tag in d0 d4096; do
      START=$(date +%s.%N)
      if [[ "$variant" == solo ]]; then
        chat "$OUT/prof-solo-$tag-req.json" > "$OUT/prof-solo-$tag-resp.json" \
          || true
      else
        for i in 1 2 3 4; do { chat "$OUT/prof-c4-$tag-req.json" > \
          "$OUT/prof-c4-$tag-$i.json" || true; } & done; wait
      fi
      ELAPSED=$(python3 -c "print(f'{$(date +%s.%N)-$START:.2f}')")
      echo "$variant $tag $ELAPSED" >> "$OUT/prof-walls.txt"
      log "prof probe $variant $tag done (${ELAPSED}s)"
    done
  done
  curl -s -m 10 "http://127.0.0.1:$PORT/health" > "$OUT/prof-health-after.json" || true
  python3 - "$OUT" >> "$P" <<'EOF'
import glob, json, sys
out = sys.argv[1]
walls = {}
for line in open(f"{out}/prof-walls.txt"):
    v, tag, t = line.split()
    walls[f"{v} {tag}"] = float(t)
for variant in ("solo", "c4"):
    for tag in ("d0", "d4096"):
        total = 0
        for f in glob.glob(f"{out}/prof-{variant}-{tag}-resp*.json") or glob.glob(f"{out}/prof-{variant}-{tag}-[0-9]*.json"):
            try: total += json.load(open(f))["usage"]["completion_tokens"]
            except Exception: pass
        t = walls.get(f"{variant} {tag}", 0)
        rate = f"{total/t:,.1f} tok/s aggregate" if t > 0 and total else "rate n/a"
        print(f"- {variant} {tag}: {t:.1f}s wall, {total} completion tokens -> {rate}")
try:
    b = json.load(open(f"{out}/prof-health-before.json")); a = json.load(open(f"{out}/prof-health-after.json"))
    for k in ("drafted", "accepted", "rounds"):
        if isinstance(b, dict) and k in b: print(f"- health {k}: {b.get(k)} -> {a.get(k)}")
except Exception as e:
    print(f"- health delta unavailable: {e}")
EOF
  echo "## head prof lines (per draft-window section averages, ms/call)" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 | grep "glm prof" | tail -24 >> "$P" || \
    true
  echo "## worker prof lines" >> "$P"
  ssh -o BatchMode=yes "$WORKER" \
    "docker logs $CONTAINER_NAME 2>&1 | grep 'glm prof' | tail -24" >> "$P" \
    2>/dev/null || true
  touch "$OUT/.prof.done"
fi

# ---------------------------------------------------------------------------
# phase: depth — the forum-taught gate: fact+needle probes at 8k/64k/192k/384k
# ---------------------------------------------------------------------------
if want depth && ! phase_done depth; then
  log "=== depth"
  P="$OUT/04-depth.md"; : > "$P"
  echo "# depth gate (the STANDING config: dense4fp8 + TF_GLM_INDEX_CUDA=1 + vision, 524288x4; community bar: production 93.9%)" >> "$P"
  echo "- references: the v1.1.6-era receipt 12/12 (campaign-20261027-124115, the top4cfg re-qual); this run re-qualifies the current default end to end" >> "$P"
  restart
  python3 - "$OUT" "$FILL_WORDS" <<'EOF'
import json, random, sys
out, words, seed = sys.argv[1], sys.argv[2].split(), 987
facts = [("the loading-bay access code", "XJ-4821"),
         ("the maintenance vendor's name", "Ostergaard"),
         ("the coolant batch number", "B-2214-C"),
         ("the inspection due date", "March 3rd")]
for depth in (8000, 64000, 192000, 384000):
    random.seed(seed + depth)
    n = depth // 4                      # ~4 chars/token with the trailing spaces
    body = []
    anchor = (n * 3) // 5               # facts sit ~60% deep, as in grown sessions
    for i in range(n):
        body.append(words[i % len(words)] + (f"-{i%89}" if i % 13 == 0 else ""))
        if i == anchor:
            for j, (q, a) in enumerate(facts[:3]):
                body.append(f" Record {j}: {q} is {a}. ")
    prompt = " ".join(body) + (
        "\n\nFrom the records above, answer in one line each:\n"
        + "\n".join(f"{j+1}. What is {q}?" for j, (q, _) in enumerate(facts[:3]))
        + "\nAnswer with the three values only."
    )
    json.dump({"model": "GLM-5.3-Flash-EXL3",
               "messages": [{"role": "user", "content": prompt}],
               "temperature": 0, "max_tokens": 512}, open(f"{out}/depth-{depth}-req.json", "w"))
    json.dump(facts[:3], open(f"{out}/depth-{depth}-facts.json", "w"))
EOF
  for depth in 8000 64000 192000 384000; do
    log "depth probe at $depth"
    chat "$OUT/depth-$depth-req.json" > "$OUT/depth-$depth-resp.json" || true
    C=$(content_of "$OUT/depth-$depth-resp.json" 2>/dev/null || echo "")
    HITS=0; TOTAL=0
    while IFS= read -r ans; do
      TOTAL=$((TOTAL+1)); [[ "$C" == *"$ans"* ]] && HITS=$((HITS+1))
    done < <(python3 -c 'import json,sys; print("\n".join(a for _,a in json.load(open(sys.argv[1]))))' "$OUT/depth-$depth-facts.json")
    echo "- depth $depth: $HITS/$TOTAL facts retrieved" >> "$P"
  done
  touch "$OUT/.depth.done"
fi

# ---------------------------------------------------------------------------
# phase: cliff — 4-stream decode with vs without one structured-output request
# ---------------------------------------------------------------------------
if want cliff && ! phase_done cliff; then
  log "=== cliff"
  P="$OUT/05-cliff.md"; : > "$P"
  echo "# concurrency cliff: one structured request in the batch (MaTeZZ's mechanism)" >> "$P"
  python3 - "$OUT" <<'EOF'
import json, sys
plain = {"model": "GLM-5.3-Flash-EXL3",
         "messages": [{"role": "user", "content": "Write a 200-word technical description of a harbor crane. Do not use any formatting."}],
         "temperature": 0, "max_tokens": 256}
json.dump(plain, open(f"{sys.argv[1]}/cliff-plain.json", "w"))
schema = dict(plain)
schema["response_format"] = {"type": "json_schema", "json_schema": {
    "name": "crane", "strict": True,
    "schema": {"type": "object", "properties": {"description": {"type": "string"}},
               "required": ["description"], "additionalProperties": False}}}
json.dump(schema, open(f"{sys.argv[1]}/cliff-schema.json", "w"))
EOF
  for variant in plain schema; do
    START=$(date +%s.%N)
    for i in 1 2 3 4; do
      if [[ "$variant" == schema && $i -eq 4 ]]; then \
        F="$OUT/cliff-schema.json"; else F="$OUT/cliff-plain.json"; fi
      { chat "$F" > "$OUT/cliff-$variant-$i.json" || true; } &
    done; wait
    ELAPSED=$(python3 -c "print(f'{$(date +%s.%N)-$START:.1f}')")
    echo "- batch of 4 with one $variant request: ${ELAPSED}s wall for 4x256 tokens" >> "$P"
  done
  echo "- verdict: if the schema batch is much slower, the structured-request draft-truncation cliff exists here too" >> "$P"
  touch "$OUT/.cliff.done"
fi

# ---------------------------------------------------------------------------
# phase: prefill — corrected probe 3 (~14k tokens)
# ---------------------------------------------------------------------------
if want prefill && ! phase_done prefill; then
  log "=== prefill"
  P="$OUT/06-prefill.md"; : > "$P"
  # this phase only probes — make sure a server is actually up (the climb phase
  # may
  # have ended on a refusal with the stack down)
  curl -s -m 5 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 || \
    restart_fb DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4
  python3 - "$OUT" "$FILL_WORDS" <<'EOF'
import json, sys
words, n = sys.argv[2].split(), 14000
body = " ".join(words[i % len(words)] + (f"-{i%83}" if i % 17 == 0 else "") for i in range(n))
json.dump({"model": "GLM-5.3-Flash-EXL3",
           "messages": [{"role": "user", "content": body + "\n\nReply with exactly: read complete."}],
           "temperature": 0, "max_tokens": 1}, open(f"{sys.argv[1]}/prefill-req.json", "w"))
EOF
  T=$(curl -s -o "$OUT/prefill-resp.json" -m 900 -w '%{time_total}' \
        "http://127.0.0.1:$PORT/v1/chat/completions" \
        -H 'Content-Type: application/json' --data @"$OUT/prefill-req.json") || true
  python3 - "$OUT/prefill-resp.json" "${T:-0}" >> "$P" <<'EOF'
import json, sys
try:
    u = json.load(open(sys.argv[1]))["usage"]
    pt = u.get("prompt_tokens") or 0
    t = float(sys.argv[2] or 0)
    rate = f" = {pt/t:,.0f} tok/s prefill" if t > 0.5 and pt else ""
    print(f"- usage: {pt:,} prompt tokens; wall {t:.1f}s (max_tokens=1, so wall is prefill + one decode step){rate}")
    print(f"- cached: {u.get('prompt_tokens_details')}")
except Exception as e:
    print(f"- prefill probe failed to parse: {e} (curl wall {sys.argv[2]}s)")
EOF
  echo "- compare with the v1.1.0 ~625 t/s and the pp2048 cells (~1,030 t/s) in TOOL_EVAL_TESTING.md" >> "$P"
  touch "$OUT/.prefill.done"
fi

# ---------------------------------------------------------------------------
# phase: rung — the 524288x1 goal rung
# ---------------------------------------------------------------------------
if want rung && ! phase_done rung; then
  log "=== rung 524288x1"
  P="$OUT/07-rung.md"; : > "$P"
  echo "# 524288 x PARALLEL=1 (the goal rung; production-parity window)" >> "$P"
  restart DENSE_BITS=8 HEAD_BITS=8 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=1
  echo "- server: $(serve_line)" >> "$P"; echo "- $(roce_state)" >> "$P"
  chat "$OUT/depth-8000-req.json" > "$OUT/rung-probe.json" || true
  C=$(content_of "$OUT/rung-probe.json" 2>/dev/null || echo "")
  HITS=0
  while IFS= read -r ans; do [[ "$C" == *"$ans"* ]] && HITS=$((HITS+1)); done \
    < <(python3 -c 'import json,sys; print("\n".join(a for _,a in json.load(open(sys.argv[1]))))' "$OUT/depth-8000-facts.json")
  echo "- 8k-depth probe at the rung: $HITS/3 facts retrieved" >> "$P"
  touch "$OUT/.rung.done"
fi

# (the bpw4sweep/bpw3sweep session phases RETIRED round 132 — the 4bpw sweep
# receipted (TR3 94 / MIA 94 / Focus 93 / AZ 90 — docs/bpw4-sweep-cards.svg, the
# receipts in results/bpw4sweep/) and the 3bpw track CLOSED on the engine's
# 4-bit
# expert floor: the CUDA family reads 4-bit EXL3 experts — all three community
# packs refused (UnsupportedQuant). Re-run patterns: git history.

# (the postbump phase RETIRED round 133 (cont. 7) — the verdicts: the
# deep-prefill curve LINEAR at ~0.785 ms/tok, reproduced twice (33.7/66.9/133.4
# s at 42k/85k/170k; the re-run delta < 0.5%); glm-tail-release RETIRED (the
# no-patch serve byte-identical on memory AND speed — 14.1 GiB left, 68.8 s at
# 87.4k); TF_GLM_KV_HOST non-viable on our shape (refused on fp8 by design —
# the engine names pages+bf16 — and every request timed out on bf16+pages).
# Receipts: results/postbump/. Re-run patterns: git history.)
# (the deepdelta phase RETIRED round 133 (cont. 9) — the receipt: the #1577
# deep delta is −2.6 to −3.5% at 50k-204k fills (v1.2.2 uniformly faster, both
# curves linear at 0.79 vs 0.81 ms/tok) — the low end of the 5-14% claim (that
# was TP=3; we are TP=2). The identical-fill comparison is self-consistent
# (both legs' prompt_tokens match exactly). Receipts: results/deepdelta/.
# Re-run patterns: git history.)






# ---------------------------------------------------------------------------
# phase: duel — the sharp, short head-to-head. The SAME probes on production
# (read-only, run first while production is up) and on our stack (after one
# restart). Five instruments, ~4 min per engine, every number a direct
# measurement of the thing it names — no bench rows, no derivation:
#   1. solo decode rate, TWICE (the stability test): greedy, 2048 tokens,
#      completion/wall — the pair's delta is the instrument's noise floor;
#   2. inter-token latency from the SSE stream (per-chunk mean/p50/p95 — the
#      decode rhythm, where the drafter's accept/verify pattern shows);
#   3. prefill slope: max_tokens=1 at d0/d4096/d8192 — the d0 TTFT is the fixed
#      overhead, the deltas give ms/token of prefill;
#   4. the drafter's acceptance counters from /health (deltas around the decode
#      pair): drafted/accepted/rounds;
#   5. c2/c4 aggregate decode (the honest concurrency instrument, measured —
#      not derived — on both engines).
# Production arm skipped with a note when production is down; the handover
# prompt follows the duel's production-arm pattern when it is up.
# ---------------------------------------------------------------------------
if want duel && ! phase_done duel; then
  log "=== duel (the sharp head-to-head: the baseline arm first, then ours)"
  P="$OUT/07-duel.md"; : > "$P"
  echo "# duel (five direct instruments, same probes on both engines; no bench rows)" >> "$P"

  # NATIVE-vs-NATIVE (the round-139 (user) directive): the Python recipe is
  # retired —
  # the baseline arm is THIS REPO's own promoted config, started FOR TESTING on
  # 8001
  # (the intent-keyed start; the promoted repo IS the baseline arm now). The
  # candidate arm ("ours") carries the campaign's PATCHES (the standing stack by
  # default; MMS2_DUEL_PATCHES overrides — the candidate-duel pattern).
  # The failure shape the round-139 void fixed: the ours arm's restart happens
  # ONLY
  # after the baseline arm's stop, and a restart failure DIES the phase — the
  # two
  # arms must never share 8001, and a dead arm can never fall through silently
  # (the round-139 void: the duel started the baseline on 8001, then restarted
  # the
  # ours arm WITHOUT stopping the baseline first — the round-132 port guard
  # refused,
  # the phase fell through, the baseline sat idle on both GPUs, and the window's
  # docker-stop-then-die killed the wrapper before its EXIT trap).
  log "duel: stopping the testing stack to free 8001"
  ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
  log \
    "duel: the baseline arm (the promoted config) starting FOR TESTING on 8001"
  PORT=8001 ./scripts/start.sh </dev/null >>"$LOG" 2>&1 || {
    echo "- the baseline arm refused to start on 8001 — its refusal is the receipt; the duel is void" >> "$P"
    touch "$OUT/.duel.done"
    log "duel: the baseline arm refused — phase void (fail-honest)"
    exit 0
  }
  BASE_MODEL=$(curl -s -m 10 "http://127.0.0.1:8001/v1/models" | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")') || BASE_MODEL=""
  BASE_MODEL="${BASE_MODEL:-$SERVED_NAME}"
  echo "## baseline (the promoted config, read-only on the testing port 8001; model $BASE_MODEL)" >> "$P"
  PROD_PORT_SAVE="$PROD_PORT"
  PROD_PORT=8001 duel_arm baseline "$BASE_MODEL"
  PROD_PORT="$PROD_PORT_SAVE"
  log "baseline probed — stopping it for the ours arm (restored by the window" \
    "flow's exit path)"
  ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
  if docker ps --format '{{.Names}}' | grep -qx "$CONTAINER_NAME"; then
    die \
      "the baseline arm still runs after the stop — the ours arm needs the GPUs"
  fi
  # the ours arm rides the STANDING config's stack unless a candidate overrides
  # it
  # (MMS2_DUEL_PATCHES — the candidate-duel pattern; a standalone duel launch
  # has it
  # unset, and the bare ${MMS2_DUEL_PATCHES-} expanded to the EMPTY opt-out list
  # —
  # the stock build refused the adopted fp8+pages mode and the first v1.2.4 duel
  # re-pair burned on exactly that, campaign-20261107-160107).
  restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
    PATCHES="${MMS2_DUEL_PATCHES-${PATCHES-}}" || {
    echo "- the ours arm refused to start — the duel is void (fail-honest; the baseline arm is stopped, production comes back on the exit path)" >> "$P"
    touch "$OUT/.duel.done"
    log "duel: the ours arm refused — phase void (fail-honest)"
    exit 0
  }
  echo "## ours (dense4fp8 @ 512K x4${MMS2_DUEL_PATCHES:+, the MMS2_DUEL_PATCHES candidate}; ${MMS2_DUEL_PATCHES:-the standing stack})" >> "$P"
  duel_arm ours "$SERVED_NAME"
  touch "$OUT/.duel.done"
fi

# ---------------------------------------------------------------------------
# phase: confirm — the knob sweep's one sharp lead, reproduced or retired:
# TF_GLM_PROMPT_STEPS=0 took c2 @ d8192 aggregate 17.3 → 33.1 t/s (1.9×) in
# campaign-20261023-200302 on a row that is tight across five rounds. Two
# independent restarts + benches decide; the receipt prints the comparison
# against the dense4fp8 baseline explicitly.
# ---------------------------------------------------------------------------
if want confirm && ! phase_done confirm; then
  log "=== confirm (steps0 twice: does the 1.9x c2@d8192 lead reproduce?)"
  P="$OUT/08-confirm.md"; : > "$P"
  echo "# confirm (TF_GLM_PROMPT_STEPS=0, dense4fp8 @ 512K x4; two independent restarts)" >> "$P"
  echo "- the lead being tested: c2 @ d8192 aggregate 17.3 → 33.1 t/s (campaign-20261023-200302)" >> "$P"
  for r in a b; do
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
      TF_GLM_PROMPT_STEPS=0; then
      echo "## run $r (load $(( $(date +%s) - S )) s)" >> "$P"
      bench_perf "confirm-$r" "$OUT/confirm-$r" 4 >> "$P"
    else
      echo "## run $r — refused to start" >> "$P"
      docker logs "$CONTAINER_NAME" 2>&1 | tail -2 >> "$P"
    fi
  done
  python3 - "$OUT" >> "$P" <<'PYEOF'
import glob, sys
out = sys.argv[1]
rows = {}
for f in sorted(glob.glob(f"{out}/confirm-*/2026/*/*/*.md")):
    run = f.split("/confirm-")[1].split("/")[0]
    for line in open(f):
        for probe in ("| pp2048 tg128 @ d0 |", "| pp2048 tg128 @ d8192 c2 |", "| pp2048 tg128 @ d8192 c4 |", "| pp2048 tg128 @ d4096 c2 |"):
            if line.startswith(probe):
                cells = [c.strip() for c in line.split("|")[1:-1]]
                rows[f"{run} {probe.replace('| pp2048 tg128 @','').strip()}"] = cells[1]
for k in sorted(rows):
    print(f"- {k}: tg {rows[k]} t/s")
print("- baseline (dense4fp8 receipts): d0 49.9; d4096 c2 24.0; d8192 c2 17.3; d8192 c4 13.3")
print("- the lead reproduces if d8192 c2 lands near 33 again; near 17 retires it")
PYEOF
  touch "$OUT/.confirm.done"
fi
# ---------------------------------------------------------------------------

# phase: cachefixqual (SESSION-SPECIFIC; retires with the receipt). The #2699
# recovery A/B: the v1.2.6 pool plan funds ZERO of the 16 TF_KV_SHARE kept
# states. slots at the standing config (v1.2.5 funded 2) — the bigger fixed
# parts (#2257: window_rows 8 -> 32 moved the KDA projection into each stream,
# +51 MiB/stream) ate the slots' room. The serve line names the fix:
# --prompt-cache-gib 4 holds all 16. The battery: the OFF arm (the standing
# config: no prompt cache) vs the ON arm (--prompt-cache-gib 4). The
# PLACED-flag witnesses (window 33's ON arm was a PLACEBO — its env name was
# doubled, PROMPT_PROMPT_CACHE_GIB, and nothing read it; the OFF-vs-ON
# comparison measured room drift on two identical cacheless serves): the
# container argv must carry --prompt-cache-gib 4, the serve line must print
# the fully-funded phrasing "16 kept states' slots" (no "of TF_KV_SHARE=" and
# no advice tail), and the room-funds clip report must be ABSENT. The
# turn-1/turn-2 walls are REFERENCE only (window 33's lesson: a follow-up
# turn re-prefills its longer history — the walls measure re-prefill, not
# resume; g3 + the funded-slots line are the resume witnesses). The §2
# content gates + hardmode 95 + the vision 4/4 + the greedy same-bits sha
# guard the ON arm, and the bench + steady-state decode (the pool pages the
# ON arm cedes must not move the decode cells outside the bands), and the ON
# arm must keep its third 524288 window (the cache_first reserve must not eat
# it). Adoption moves config.sh's PROMPT_CACHE_GIB default.
# ---------------------------------------------------------------------------
if want cachefixqual && ! phase_done cachefixqual; then
  log "=== cachefixqual (the #2699 recovery: --prompt-cache-gib 4 vs the" \
    "cacheless standing)"
  P="$OUT/11-cachefixqual.md"; : > "$P"
  echo "# cachefixqual (the #2699 recovery: the standing cacheless config vs --prompt-cache-gib 4; dense4fp8 @ 512K x4 on the testing port)" >> "$P"
  for arm in off on; do
    S=$(date +%s)
    if [ "$arm" = on ]; then CFENV="PROMPT_CACHE_GIB=4"; else CFENV=""; fi
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
      $CFENV; then
      echo "## the $arm arm (load $(( $(date +%s) - S )) s)" >> "$P"
      # the PLACED-flag witness (window 33's placebo lesson): the container argv
      # itself must carry --prompt-cache-gib 4 — the serve line's advice tail
      # ("--prompt-cache-gib 4 holds all 16") prints regardless and proves
      # nothing.
      # Guards (window 34's lesson): every grep in an assignment is guarded — a
      # bare grep at a pipeline's end exits 1 on no-match and set -e kills the
      # phase.
      argv_flags=$(docker inspect --format "{{.Config.Cmd}}" "$CONTAINER_NAME" \
        2>/dev/null | tr " " "\n" | { grep -A1 "^--prompt-cache-gib$" || true; \
        } | tail -1)
      if [ "$arm" = on ]; then
        if [ "$argv_flags" = "4" ]; then
          echo "- the argv witness: --prompt-cache-gib 4 PLACED" >> "$P"
        else
          echo "- the argv witness: FAILED (the container runs WITHOUT --prompt-cache-gib; argv tail: ${argv_flags:-absent})" >> "$P"
        fi
      else
        echo "- the argv witness: the flag absent as intended (${argv_flags:-absent})" >> "$P"
      fi
      echo "- the serve line: $(serve_line | grep -oE "taking [0-9]+ pages of \
        512 rows \\([0-9.]+ GiB\\)|no prompt cache[^;]*|[0-9]+ of \
        TF_KV_SHARE=[0-9]+ kept states[^;]*|[0-9]+ kept states. \
        slots[^;]*)" | head -2)" >> "$P"
      echo "- the serve line full: $(serve_line)" >> "$P"
      docker logs "$CONTAINER_NAME" 2>&1 | grep -E "prompt cache|kept states" | tail -2 >> "$P" || true
      # the funded witness: the fully-funded phrasing has NO "of TF_KV_SHARE="
      # and
      # no advice tail; the clip report ("the room funds ... of the ... asks")
      # appears only when the room does not fund the full ask
      # (cuda_kv_pool.zig:183).
      if [ "$arm" = on ]; then
        if docker logs "$CONTAINER_NAME" 2>&1 | grep -q "the room funds"; then
          echo "- the clip report: PRESENT (the room did not fund the full 4 GiB ask — a budget clip, not a placebo)" >> "$P"
        else
          echo "- the clip report: ABSENT (the room funded the ask or no cache asked)" >> "$P"
        fi
      fi
      docker logs "$CONTAINER_NAME" 2>&1 | { grep -c "enough for 3 at a 524288" || true; } | sed "s/^/- the third-512K-window witness (1 expected): /" >> "$P"
      # the greedy witness (the same-bits guard):
      req_file "$OUT/cx-$arm-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
      chat "$OUT/cx-$arm-req.json" > "$OUT/cx-$arm-resp.json" || true
      echo "- the greedy content sha: $(content_sha "$OUT/cx-$arm-resp.json")" \
        >> "$P"
      # the warm-resume instrument, RELABELED reference-only (window 33's
      # lesson:
      # turn 2 re-prefills its longer history, so its wall is HIGHER than turn
      # 1's
      # by construction — the walls measure re-prefill, not resume). The resume
      # witnesses are g3 (resumed=fresh content) and the funded-slots line.
      C1=$(python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1], 'messages': [{'role': 'user', 'content': 'Remember this code word: AXIOM-4431. Reply with just the word.'}], 'max_tokens': 256, 'temperature': 0, 'seed': 7}))" "$SERVED_NAME")
      echo "$C1" > "$OUT/cx-$arm-turn1-req.json"
      T1S=$(date +%s%3N)
      chat "$OUT/cx-$arm-turn1-req.json" > "$OUT/cx-$arm-turn1.json" || true
      T1E=$(date +%s%3N)
      C2=$(python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1], 'messages': [{'role': 'user', 'content': 'Remember this code word: AXIOM-4431. Reply with just the word.'}, {'role': 'assistant', 'content': 'AXIOM-4431'}, {'role': 'user', 'content': 'What code word did I give you? Reply with just the word.'}], 'max_tokens': 256, 'temperature': 0, 'seed': 7}))" "$SERVED_NAME")
      echo "$C2" > "$OUT/cx-$arm-turn2-req.json"
      T2S=$(date +%s%3N)
      chat "$OUT/cx-$arm-turn2-req.json" > "$OUT/cx-$arm-turn2.json" || true
      T2E=$(date +%s%3N)
      # THE VALUE INSTRUMENTS (the discipline layer, window 35 on): the question
      # is not "did the slots fund" (compliance) but "did the kept states move a
      # user-visible number" (value). Two instruments, run on THIS arm's serve
      # while it stands:
      # (v1) the within-session resume delta: the g3-shaped conversation
      # computed
      #      twice (cold then immediate) — its wall delta IS the page-cache
      #      value
      #      already present cacheless; the ON arm must BEAT the OFF arm's
      #      delta.
      # (v2) the multi-turn TTFT: a ~4k-token fill, turn 2 (a follow-up on the
      #      kept history) vs turn 1 — the opencode interaction shape.
      # The anchors: cross-restart resume is COLD cacheless (7.25 s) and the
      # imprint disk path is OFF in the standing config (checked round 140
      # cont. 5) — out of scope here; a --learn question if the within-session
      # value fails.
      V1CONV="$OUT/cx-$arm-v1-conv.json"
      SERVED_MODEL="$SERVED_NAME" python3 - "$V1CONV" <<'PYV'
import json, os, sys
conv = {"model": os.environ["SERVED_MODEL"], "temperature": 0, "max_tokens": 1024,
        "messages": [{"role": "user", "content": "Remember these three codes: alpha-7391, bravo-2250, charlie-8118. Reply with exactly: codes noted."}]}
json.dump(conv, open(sys.argv[1], "w"))
PYV
      rm -f "$OUT/cx-$arm-v1-walls.txt"
      for r in cold warm; do
        S=$(date +%s%3N); curl -s -m 300 \
          "http://127.0.0.1:$PORT/v1/chat/completions" -H \
          'Content-Type: application/json' --data @"$V1CONV" -o \
          "$OUT/cx-$arm-v1-$r.json" || true; E=$(date +%s%3N)
        echo "$r $((E-S))" >> "$OUT/cx-$arm-v1-walls.txt"
      done
      python3 - "$OUT" "$arm" >> "$P" <<'PYV'
import json, sys
out, arm = sys.argv[1], sys.argv[2]
w = {}
for line in open(f"{out}/cx-{arm}-v1-walls.txt"):
    k, v = line.split(); w[k] = int(v)
try:
    a = json.load(open(f"{out}/cx-{arm}-v1-cold.json"))["choices"][0]["message"]["content"]
    b = json.load(open(f"{out}/cx-{arm}-v1-warm.json"))["choices"][0]["message"]["content"]
    same = "yes" if a == b else "NO"
except Exception as e:
    same = f"unreadable ({e})"
d = w.get("cold", 0) - w.get("warm", 0)
print("- (v1) %s arm within-session resume: cold %d ms, warm %d ms, delta %d ms; content same: %s" % (arm, w.get("cold", 0), w.get("warm", 0), d, same))
PYV
      SERVED_MODEL="$SERVED_NAME" python3 - "$OUT" "$arm" <<'PYV'
import json, os, sys
out, arm = sys.argv[1], sys.argv[2]
fill = " ".join(f"harbor-{i%89}" for i in range(900))
common = {"model": os.environ["SERVED_MODEL"], "temperature": 0, "max_tokens": 1024}
t1 = dict(common, messages=[{"role": "user", "content": fill + "\n\nSummarize the passage in two sentences."}])
t2 = dict(common, messages=[{"role": "user", "content": fill + "\n\nSummarize the passage in two sentences."},
                            {"role": "assistant", "content": "The passage catalogues harbor terms."},
                            {"role": "user", "content": "Name the first three terms you saw, comma separated."}])
json.dump(t1, open(f"{out}/cx-{arm}-v2-t1.json", "w"))
json.dump(t2, open(f"{out}/cx-{arm}-v2-t2.json", "w"))
PYV
      rm -f "$OUT/cx-$arm-v2-walls.txt"
      for r in t1 t2; do
        S=$(date +%s%3N); curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" -H 'Content-Type: application/json' --data @"$OUT/cx-$arm-v2-$r.json" -o "$OUT/cx-$arm-v2-$r-resp.json" || true; E=$(date +%s%3N)
        echo "$r $((E-S))" >> "$OUT/cx-$arm-v2-walls.txt"
      done
      python3 - "$OUT" "$arm" >> "$P" <<'PYV'
import json, sys
out, arm = sys.argv[1], sys.argv[2]
w = {}
for line in open(f"{out}/cx-{arm}-v2-walls.txt"):
    k, v = line.split(); w[k] = int(v)
d = w.get("t1", 0) - w.get("t2", 0)
print("- (v2) %s arm multi-turn TTFT: turn1 %d ms, turn2 %d ms, turn-2 saves %d ms" % (arm, w.get("t1", 0), w.get("t2", 0), d))
PYV
      python3 -c "
import json
t1 = json.load(open('$OUT/cx-$arm-turn1.json'))
t2 = json.load(open('$OUT/cx-$arm-turn2.json'))
c1 = t1['choices'][0]['message']['content']
c2 = t2['choices'][0]['message']['content']
print('- turn 1 wall: %d ms; turn 2 wall: %d ms; turn-2 content: %r (AXIOM-4431 expected); the turn-2 content correctness is the cache-resume witness' % ($T1E - $T1S, $T2E - $T2S, c2.strip()[:40]))
print('- turn 1 prompt tokens: %s, completion: %s' % (t1["usage"]["prompt_tokens"], t1["usage"]["completion_tokens"]))
print('- turn 2 prompt tokens: %s (the full history re-prefilled unless the cache resumed), completion: %s' % (t2["usage"]["prompt_tokens"], t2["usage"]["completion_tokens"]))
" >> "$P" || true
    else
      echo "## the $arm arm — REFUSED" >> "$P"; tail -4 "$LOG" | sed 's/^/  /' \
        >> "$P"
    fi
  done
  echo "## the §2 content gates (the ON arm's serve stands)" >> "$P"
  restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
    PROMPT_CACHE_GIB=4 || true
  run_gates cx DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    PROMPT_CACHE_GIB=4 || true
  echo "## hardmode (the 95 must hold, the ON arm's serve)" >> "$P"
  mkdir -p "$OUT/cxhm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run --base-url "http://127.0.0.1:$PORT" \
    --model "$model" --format openai --tokenizer "$MODEL_ID" \
    --hardmode --label "cachefixqual" --output-dir "$OUT/cxhm" --parallel 2 \
    --json-file "$OUT/cxhm/hm.json" > "$OUT/cxhm/hm.log" 2>&1 || true
  grep -o '"final_score": [0-9]*' "$OUT/cxhm/hm.json" >> "$P" 2>/dev/null || \
    true
  grep -o '"scenario_id": "TC-51", "status": "[a-z]*"' "$OUT/cxhm/hm.log" >> \
    "$P" 2>/dev/null || true
  grep -o '"scenario_id": "TC-92", "status": "[a-z]*"' "$OUT/cxhm/hm.log" >> \
    "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/cxvision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/cxvision/vision.json" > "$OUT/cxvision/vision.log" 2>&1 || true
    tail -6 "$OUT/cxvision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at scripts/vision-suite-probe.py" \
      >> "$P"
  fi
  echo \
    "## the regression watch (the bench + steady-state on the ON arm's serve)" \
    >> "$P"
  bench_perf cx "$OUT/cx-bench" 4 >> "$P" 2>&1 || true
  bf=$(mktemp /tmp/cxd.XXXXXX.json)
  python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1], 'messages': [{'role': 'user', 'content': 'Write a 400-word essay about lighthouses.'}], 'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" "$SERVED_NAME" > "$bf"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  python3 -c "import json,sys; b=json.load(open(sys.argv[1])); b['model']=sys.argv[2]; json.dump(b, open(sys.argv[1],'w'))" "$bf" "$model"
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" -H \
    'Content-Type: application/json' --data @"$bf" -o "$OUT/cx-decode.json" || \
    true
  W=$(( $(date +%s) - S )); rm -f "$bf"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/cx-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s = %.1f tok/s (wall incl. prefill)' % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  echo "- VERDICT (VALUE-FIRST, window 35 on): QUALIFIED = the flag PLACED (the argv witness) AND the funded phrasing present AND (v1) the ON arm's warm-resume wall delta BEATS the OFF arm's by >150 ms (value, not compliance) AND g3 PASS AND hardmode 95 AND the vision 4/4 AND the decode bands hold AND the third 512K window kept => PROMPT_CACHE_GIB=4 becomes the config.sh default. Flag placed but no value delta => the cacheless standing HOLDS and the question CLOSES as upstream data (no third reshape). Any guard FAIL = the battery itself failed; the cacheless standing holds and the battery gets fixed before any re-run." >> "$P"
  touch "$OUT/.cachefixqual.done"
fi
# ---------------------------------------------------------------------------
# phase: livehalf (SESSION-SPECIFIC; retires with the receipt). The #2181
# live-half A/B: TF_GLM_KV_LIVE_HALF=1 makes a kept state hold the live KDA
# half alone — the keep ~30-35% smaller (upstream's own receipt at
# docs/receipts/glm-kv-live-half-555f052d in the v1.2.6 tree: the nine-turn
# greedy conversation content-identical across on/off/fresh/main, the drafts
# identical, TTFT flat, keeps 126 vs 194 MiB at state 1). Upstream's scope
# caveat: NOT qualified at TP=2 concurrent streams, paged sequences, the
# page-sharing store, or fp8 KV — our shape; this battery decides. The
# value-first question (the stage brief, round 141 cont. 3): does the knob
# fund ALL 16 TF_KV_SHARE kept-state slots CACHELESS — closing the standing
# config's eviction warning ("TF_KV_SHARE=16 keeps 6 states ... live streams
# evict each other's before a resume") — WITHOUT losing the third 512K
# window, the decode bands, or the §2 gates? The witnesses: the serve lines
# (the slots funded + the enough-for count + the warning's absence/presence),
# the greedy same-bits sha (the ON arm must not move the deterministic
# probes), the §2 content gates, hardmode 95, the vision 4/4, the bench +
# steady-state decode inside the bands. QUALIFIED = all 16 funded cacheless
# AND enough-for >= the OFF arm's AND every guard holds => TF_GLM_KV_LIVE_HALF=1
# becomes the config.sh default. Any guard fail or a smaller room => RETIRE,
# the standing config stays, the question closes as upstream data.
# ---------------------------------------------------------------------------
if want livehalf && ! phase_done livehalf; then
  log "=== livehalf (the #2181 live-half A/B: the standing config vs" \
    "TF_GLM_KV_LIVE_HALF=1)"
  P="$OUT/12-livehalf.md"; : > "$P"
  echo "# livehalf (the #2181 live-half A/B: the standing cacheless config vs TF_GLM_KV_LIVE_HALF=1; dense4fp8 @ 512K x4 on the testing port)" >> "$P"
  for arm in off on; do
    if [ "$arm" = on ]; then LHENV="TF_GLM_KV_LIVE_HALF=1"; else LHENV=""; fi
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
      $LHENV; then
      echo "## the $arm arm" >> "$P"
      # the PLACED-flag witness (window 33's placebo lesson; window 36's argv
      # extraction lesson): the container argv must carry the flag as a
      # K=V env pair — inspect the Env array, not Cmd (the env var is how
      # the knob reaches the engine; the argv carries --prompt-cache-gib
      # class flags, TF_GLM_* rides the environment).
      argv_env=$(docker inspect --format \
        "{{range .Config.Env}}{{println .}}{{end}}" "$CONTAINER_NAME" \
        2>/dev/null | { grep -c "^TF_GLM_KV_LIVE_HALF=1$" || true; })
      if [ "$arm" = on ]; then
        if [ "$argv_env" -ge 1 ] 2>/dev/null; then
          echo "- the env witness: TF_GLM_KV_LIVE_HALF=1 PLACED in the container env" >> "$P"
        else
          echo "- the env witness: FAILED (the container env lacks TF_GLM_KV_LIVE_HALF=1 — a placebo arm; nothing downstream counts)" >> "$P"
        fi
      else
        echo "- the env witness: the knob absent as intended" >> "$P"
      fi
      echo "- the serve line: $(serve_line)" >> "$P"
      # the slots + enough-for witnesses straight from the serve line
      echo "- the slots witness: $(serve_line | grep -oE "[0-9]+( of \
        TF_KV_SHARE=16)? kept states. slots \([0-9.]+ GiB\)|no prompt cache")" \
        >> "$P"
      echo "- the enough-for witness: $(serve_line | grep -oE "enough for \
        [0-9]+ at a 524288")" >> "$P"
      # the eviction warning: the OFF arm's line carries it (6 of 16 funded);
      # the ON arm must NOT (all 16 funded) for the value gate to fire.
      if docker logs "$CONTAINER_NAME" 2>&1 | grep -q \
        "live streams evict each other"; then
        echo "- the eviction warning: PRESENT (the standing shape — live streams evict before a resume)" >> "$P"
      else
        echo "- the eviction warning: ABSENT" >> "$P"
      fi
      # the greedy witness (the same-bits guard):
      req_file "$OUT/lh-$arm-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
      chat "$OUT/lh-$arm-req.json" > "$OUT/lh-$arm-resp.json" || true
      echo "- the greedy content sha: $(content_sha "$OUT/lh-$arm-resp.json")" \
        >> "$P"
    else
      echo "## the $arm arm — REFUSED" >> "$P"; tail -4 "$LOG" | sed 's/^/  /' \
        >> "$P"
    fi
  done
  echo "## the §2 content gates (the ON arm's serve stands)" >> "$P"
  restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
    TF_GLM_KV_LIVE_HALF=1 || true
  run_gates lh DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_KV_LIVE_HALF=1 || true
  echo "## hardmode (the 95 must hold, the ON arm's serve)" >> "$P"
  mkdir -p "$OUT/lhhm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run --base-url "http://127.0.0.1:$PORT" \
    --model "$model" --format openai --tokenizer "$MODEL_ID" \
    --hardmode --label "livehalf" --output-dir "$OUT/lhhm" --parallel 2 \
    --json-file "$OUT/lhhm/hm.json" > "$OUT/lhhm/hm.log" 2>&1 || true
  grep -o '"final_score": [0-9]*' "$OUT/lhhm/hm.json" >> "$P" 2>/dev/null || \
    true
  grep -o '"scenario_id": "TC-51", "status": "[a-z]*"' "$OUT/lhhm/hm.log" >> \
    "$P" 2>/dev/null || true
  grep -o '"scenario_id": "TC-92", "status": "[a-z]*"' "$OUT/lhhm/hm.log" >> \
    "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/lhvision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/lhvision/vision.json" > "$OUT/lhvision/vision.log" 2>&1 || true
    tail -6 "$OUT/lhvision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at scripts/vision-suite-probe.py" \
      >> "$P"
  fi
  echo \
    "## the regression watch (the bench + steady-state on the ON arm's serve)" \
    >> "$P"
  bench_perf lh "$OUT/lh-bench" 4 >> "$P" 2>&1 || true
  bf=$(mktemp /tmp/lh.XXXXXX.json)
  python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1], 'messages': [{'role': 'user', 'content': 'Write a 400-word essay about lighthouses.'}], 'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" "$SERVED_NAME" > "$bf"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  python3 -c "import json,sys; b=json.load(open(sys.argv[1])); b['model']=sys.argv[2]; json.dump(b, open(sys.argv[1],'w'))" "$bf" "$model"
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" -H \
    'Content-Type: application/json' --data @"$bf" -o "$OUT/lh-decode.json" || \
    true
  W=$(( $(date +%s) - S )); rm -f "$bf"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/lh-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s = %.1f tok/s (wall incl. prefill; the band: 70-76)' % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  echo "- VERDICT (VALUE-FIRST, window 37 on): QUALIFIED = the env PLACED (the container-env witness) AND all 16 slots funded CACHELESS (the ON arm's serve line) AND the enough-for count >= the OFF arm's AND the eviction warning ABSENT on the ON arm AND the greedy sha == the standing 80cc3802… AND the §2 gates ALL PASS AND hardmode 95 AND the vision 4/4 AND the bench/decode bands hold => TF_GLM_KV_LIVE_HALF=1 becomes the config.sh default. Any witness/guard miss => RETIRE: the knob goes nowhere, the standing config stays, the question closes as upstream data (upstream's scope caveat stands: not qualified on our shape)." >> "$P"
  touch "$OUT/.livehalf.done"
fi

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# phase: draftlive — RETIRED (window 48's value-first verdict,
# campaign-20261111-153202: the value gate MISSED decisively on the
# decode trade — the composition's c4 aggregate 35.1 t/s vs the gate's
# ≤5%-of-185.1 ask, an ~81% decode loss; the solo decode halved too:
# DFlash2 drafts are worth ~2× on decode on our shape, the ITL probe's
# chunk count the mechanism (2,017 single-token chunks vs 501 multi-
# token chunks for the same 2,048 tokens). The resume value the
# composition bought (5.22 vs 5.42 s, −3.7%) is two orders too small.
# The standing DRAFTS=1 config stays; neither knob moves. The fund
# question answered YES anyway — 15 of 16 slots funded, enough-for 3 →
# 4 — recorded as structure: the only lever that funds the store costs
# the drafter, and the drafter pays for itself ~2× on decode. LESSON
# carried: the DRAFTS env witness printed a FALSE placebo — DRAFTS is a
# config-side K=V consumed on the HOST (config.sh's arg builder), never
# in the container env; the witness instrument must match the knob's
# forwarding path (container-env witnesses for TF_GLM_* env-forwarded
# knobs; serve-line/campaign-log witnesses for config-side pairs).
# The window-drift watch FIRED the same window: the OFF arm's c4 195.8
# is the fourth consecutive first-arm climb — the c4 instrument's
# absolute level drifts, only order-matched same-window comparisons
# are valid value gates. Full trail: docs/TOOL_EVAL_TESTING.md,
# docs/LAUNCH.md round 141 cont. 22.
# ---------------------------------------------------------------------------
DRAFTLIVE_RETIRED=1
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# phase: driftmap — RETIRED (window 49's receipt, campaign-20261111-170638:
# the drift model the value gates cite). THE MODEL: the within-window
# slope is FLAT — c4 −0.19 t/s/serve across six fresh serves (196.8 →
# 195.5, −0.7%; solo −0.05, c2 −0.02), the clocks flat (3,894–3,898 MHz
# both hosts) — so the c4 window-drift the watch fired on (170.0 →
# 182.0 → 185.1 → 195.8 across w45/46/47/48) lives in the WINDOW-TO-
# WINDOW channel (host state across days/reboots), NOT the order term.
# THE VALUE-GATE RULE, made precise: order-matched same-window
# comparison is sufficient (no order-index correction); NO cross-window
# c4 comparison is valid as a delta; any value gate whose margin is
# inside the ±5%-per-window drift band judges on order-matched
# same-window instruments exclusively. The #2793 adoption's value
# (+7.1% to +8.9% order-matched) clears the band and stands. A
# guard-timing artifact recorded honestly: serves 1–3's receipt lines
# said FAILED while every checked artifact was valid (all 24 c4
# envelopes real, 24 unique ids; the guard logic re-run against the
# saved files passes 6/6) — the phase's first campaign run's glob
# raced the c4 writes; the aggregates the map read came from the same
# valid files, the model stands, and future value-guard glob checks
# wait for the writes (the budgetsqual/duel pattern's `wait` covers the
# c4 loop; the lesson is the guard must read the run's OWN settled
# state, not a concurrently-written one).
# ---------------------------------------------------------------------------
DRIFTMAP_RETIRED=1

# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# phase: warmttft — RETIRED (window 50's receipt, campaign-20261111-174642:
# the row re-anchored AND a stale-receipt catch landed). THE RE-ANCHOR: the
# warm resume on the adopted engine reads 945 ms (d8192, cached=6144) /
# 1,347 ms (d4096, cached=2048) — ~3.1× the row's old 302 ms receipt and
# ~4.5× production's full-hit skip (~212 ms). THE CATCH: the old receipt
# was measured on the WINDOW-MODE KV architecture (the v1.2.1-era whole-
# window 3.7 GiB cache, campaign-20261102-233025); the current paged-pool +
# share-store architecture changed under the row — a re-anchor, not a
# regression claim; the anchors' row carries the architecture-change note.
# THE QUESTION IT NAMED (the ledger's OPEN item): where the warm-resume
# cost lives in the paged+share era — the page restore's granularity, the
# share-store slot lookup, or the fp8 page readback; the stage brief needs
# the source read first (the round-34 shape: root-cause before instrument).
# The depth fact ladder re-qualified 12/12 on the adopted engine in the
# same window (the context front holds).
# ---------------------------------------------------------------------------
WARMTTFT_RETIRED=1
# ---------------------------------------------------------------------------
# phase: warmkeep (SESSION-SPECIFIC; RETIRED with its receipt, round 141
# cont. 43 — window 61's valid A/B read the kill criterion (the warm
# parity; the end state never admitted on the GLM native serving path);
# the phase is dead code now and takes no launches; the receipts stand in
# results/campaign-20261112-023109 and the arc's record in LAUNCH.md).
# The warm-resume cost decomposition, leg 2: the END-STATE keep A/B, v2. The
# first run (window 52, campaign-20261111-232645) was VOID as a value
# instrument: the A/B was structurally an A/A (the port has no env gate —
# both arms ran the same binary) AND the probes tokenized to 3,719/7,424
# tokens — never page-aligned, so the radix could not hold an end state
# and the skip had nothing to hit. This rewrite fixes both: the OFF arm
# runs the 18-patch image (PATCHES minus 023), the ON arm the 19-patch
# image (the fork mechanism) — an IMAGE-pair A/B, the round-139
# native-vs-native duel's shape; the probes PAD the fill until the
# engine's own prompt= line reads exactly page-aligned lengths (4,096
# and 8,192 tokens, one calibration round per probe against the done
# line). The value-if-yes unchanged: the anchors' warm-TTFT row moves
# from ~945 ms toward production's ~212 ms full-hit skip. The greedy
# witness (80cc3802…) runs on both arms.
# ---------------------------------------------------------------------------
# the phase is retired and its LIVE CODE is REMOVED (the (user) round-141
# review): the
# stub pattern only — no launchable path exists; a stray 'warmkeep' launch now
# refuses
# at the launcher's phase-name gate. The receipts:
# results/campaign-20261112-023109
# and the arc's record in docs/LAUNCH.md round 141 cont. 33-43.
WARMKEEP_RETIRED=1
# ---------------------------------------------------------------------------
# phase: regresswatch (SESSION-SPECIFIC; retires with the receipt). The
# concurrent-resume regression watch on v1.2.6: the round-133 adoption
# receipted the concurrent 4-prefix resume at 4/4 cache hits, ttft ~1.84 s
# each, the aggregate ~7.4 s (kvshare2, campaign-20261106-092703) — on the
# v1.2.3 engine's pool plan. v1.2.6's #2257 changed the plan under that
# receipt (window_rows 8 -> 32, +51 MiB/stream fixed, 2 of the 16 TF_KV_SHARE
# slots eaten): window 37's serve lines fund 3-5 of 16 where v1.2.5 funded
# more. Does the four-prefix resume still hit 4/4 on the standing config?
# ONE arm — the standing config, no knob, no A/B: the comparison is against
# the round-133 receipt. The instrument is the kvshare2 probe's exact shape
# (four d4096 fill prefixes, cold sequential; the solo warm re-send of cc1;
# the four concurrent warms). The engine's per-request lines carry cached=
# — the verdict reads them. VALUE: a regression caught protects the opencode
# multi-turn interaction's resume cost; a pass re-anchors the adopted
# instrument's receipt on the current engine. No adoption branch: the
# standing config does not change on either outcome.
# ---------------------------------------------------------------------------
if want regresswatch && ! phase_done regresswatch; then
  log "=== regresswatch (the concurrent 4-prefix resume on the v1.2.6 pool plan: the kvshare2 shape, one arm)"
  P="$OUT/13-regresswatch.md"; : > "$P"
  echo "# regresswatch (the concurrent 4-prefix resume on v1.2.6's #2257 pool plan — the standing config vs the round-133 kvshare2 receipt: 4/4 cached, ttft ~1.84 s, aggregate ~7.4 s)" >> "$P"
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4; \
    then
    echo "- the serve line: $(serve_line)" >> "$P"
    echo "- the slots funded: $(serve_line | grep -oE "[0-9]+ of TF_KV_SHARE=16 kept states[^;]*|[0-9]+ kept states. slots \([0-9.]+ GiB\)")" >> "$P"
    mark() { echo "- --- $1 ---" >> "$P"; docker logs "$CONTAINER_NAME" 2>&1 | \
      grep -iE "prompt cache|store|keep|evict|resumed" | tail -4 | sed \
      's/^/  /' >> "$P"; }
    # 4 distinct d4096 prefixes, cold sequential (the kvshare2 contract
    # verbatim)
    for i in 1 2 3 4; do
      bf="$OUT/rw-cc$i.json"
      FILL_WORDS="$FILL_WORDS" python3 -c "
import json, os, sys
words = os.environ['FILL_WORDS'].split(); off = int(sys.argv[1])
fill = ' '.join(w if i % 11 == 0 else w + f'-{(i + off) % 89}' for i, w in ((i, words[i % len(words)]) for i in range(4096 // 4)))
json.dump({'model': 'X', 'temperature': 0, 'max_tokens': 1, 'messages': [{'role': 'user', 'content': fill + ' Name three colors.'}]}, open(sys.argv[2], 'w'))
" "$((i * 7))" "$bf"
      python3 -c "import json,sys; b=json.load(open(sys.argv[1])); b['model']=sys.argv[2]; json.dump(b, open(sys.argv[1],'w'))" "$bf" "$SERVED_NAME"
      T=$(curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" -H 'Content-Type: application/json' --data @"$bf" -o "$OUT/rw-cc$i-r.json" -w "%{time_starttransfer}" 2>/dev/null || echo 0)
      echo "- cc$i cold ttft_wall ${T}s" >> "$P"
    done
    mark "after the 4 colds (did all four keep?)"
    # the solo warm: cc1 again — does it hit?
    T=$(curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" -H \
      'Content-Type: application/json' --data @"$OUT/rw-cc1.json" -o \
      "$OUT/rw-solo.json" -w "%{time_starttransfer}" 2>/dev/null || echo 0)
    echo "- cc1 WARM SOLO ttft_wall ${T}s (the round-133 receipt: 1.841 s — a hit; the page cache over the pool's pages should hit in BOTH cases now)" >> "$P"
    mark "after the solo warm (hit or evicted?)"
    # the 4 concurrent warms
    S=$(date +%s.%N)
    for i in 1 2 3 4; do
      curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" -H \
        'Content-Type: application/json' --data @"$OUT/rw-cc$i.json" -o \
        "$OUT/rw-cc$i-w.json" || true
    done &
    wait
    E=$(date +%s.%N)
    echo "- the 4 concurrent resumes: $(python3 -c "print(f'{$E-$S:.2f}')") s aggregate (the round-133 receipt: 7.41 s)" >> "$P"
    mark "after the concurrent warms"
    echo "- the concurrent warms' engine lines (cached= is the verdict):" >> \
      "$P"
    docker logs "$CONTAINER_NAME" 2>&1 | grep -oE \
      "done chatcmpl-[a-f0-9]+ .*ttft=[0-9.]+" | tail -6 | sed 's/^/  /' >> \
      "$P" || true
    echo "- VERDICT (the watch, no adoption branch): 4/4 cached>0 + the aggregate near 7.4 s => the #2257 pool plan did NOT regress the concurrent resume — the round-133 receipt re-anchors on v1.2.6. cached=0 on any prefix or the aggregate far off => a REGRESSION: the receipt lands, the ledger's watch item opens, and the shape gets its own stage brief." >> "$P"
  else
    echo "- the serve REFUSED (the refusal is the receipt):" >> "$P"
    tail -4 "$LOG" | sed 's/^/  /' >> "$P"
  fi
  touch "$OUT/.regresswatch.done"
fi
# ---------------------------------------------------------------------------
# phase: vision2744 — RETIRED (window 44's value-first verdict on the FIXED
# battery, campaign-20261111-081848: the first VALID room-gated reading —
# the room gate PASSED at 0.2 GiB, both race plumbing guards OK, the
# mechanism witness true (cached=0 on every race stream) — and the value
# gate MISSED: the room-matched interleaved race 25.53 s vs the OFF arm's
# 25.52 s (parity, −0.04%; the >5% ask unmet). The kill criterion's retire
# path fired legitimately: no value on a valid reading => RETIRE. The patch
# never entered config.sh's PATCHES (nothing to un-adopt); it stays in
# patches/ as receipted provenance, byte-identical to upstream's diff; the
# v1.2.7 rebase picks the fix up free. The #2744 question CLOSES as
# upstream data: the fix's value does not reproduce on our shape (2×GB10
# TP=2, PARALLEL=4, the 2048-row chunking, 18k/17k-token vision prompts —
# the chunk-switch re-encodes it removes cost nothing measurable here).
# The instrument's history: windows 39/40/41/42 narrowed it four times
# (the single-stream probe cannot see the owner handoff; the warm-up pair
# primed the page cache; the cold race had one image per stream at the top
# — no owner-flip exposures; the interleaved three-image shape is the
# upstream receipt's own); window 43's verdict leg died on the stale cp2-
# body name — a dead race records ~0.01 s and would SPURIOUSLY QUALIFY,
# so the race plumbing guards (both streams must answer) are the
# permanent lesson, now in the phase pattern's wake. Full trail:
# docs/TOOL_EVAL_TESTING.md, docs/LAUNCH.md round 141.
# ---------------------------------------------------------------------------
VISION2744_RETIRED=1
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# phase: budgetsqual — RETIRED (window 45's value-first verdict,
# campaign-20261111-094017: QUALIFIED — the value gate CROSSED at +6.1%).
# The #2793 shared-budgets port ADOPTED as the sixteenth patch: the
# room-matched c4 aggregate 180.4 vs the OFF arm's 170.0 t/s (+6.1%,
# beyond the >3% gate and upstream's own 3.7% greedy claim); the
# mechanism gradient confirms the blocked-lane ratchet's signature
# (solo +1.0%, c2 flat, c4 +6.1%); the greedy TEXT sha identical on all
# three serves, the room gate PASS (12.4 vs 13.0 GiB), both c4 plumbing
# guards OK, the §2 gates ALL PASS (hardmode 95 — the THIRTY-SECOND
# consecutive), the vision 4/4, the bench bands held. The patch joined
# config.sh's PATCHES default; the promoted repo mirrors it on its
# promotion sync. The phase retires with its question closed; the
# window-43 plumbing guards remain in the phase pattern's wake.
# ---------------------------------------------------------------------------
BUDGETSQUAL_RETIRED=1

# ---------------------------------------------------------------------------


# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# phase: prodcold — RETIRED (the round-139 (user) directive): its question was
# production's TRUE cold depth cost on the RETIRED Python engine (its persistent
# cache vs our fresh-process probe fills). The Python recipe is retired; the
# native engine's cold depth cost is measured directly on our own serve by the
# depth/cliff phases. Nothing re-implements this.
# ---------------------------------------------------------------------------
PRODCOLD_RETIRED=1




# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------

# v136val RETIRED (2026-11-27): the v1.3.6 bump VOID — the battery caught the
# composed stack serving DEGENERATE output from its first probe (the greedy
# witness response: content EMPTY, reasoning_content "The user user user user
# ... then, then, then"; the same-bits witness DIFFERENT; g3 FAIL; hardmode
# final_score 0 twice; the rung's 8k-depth probe 0/3 facts). The incident's
# full arc (round 163): the poisoned image tag — BOTH repos tag
# glm53-native-tf:commit (both pin commits), the testing prepare overwrote
# production's image, and the crash-net's post-reboot restart served the
# broken compose AS PRODUCTION (the user's client-left x3 on 176K prompts).
# The store rolled back to the v1.3.5-proven bodies (6906928^); the head pin
# back to 02b324ae; production re-prepared from its own repo. The receipt:
# results/campaign-20261126-221306/32-v136val.md; the re-evaluation question
# (the compose defect's bisect) is the NEXT sitting's desk work.


# ---------------------------------------------------------------------------
# phase: plain136 (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_bump-val.md carries the value gate). The bisect's
# arm A: PRISTINE upstream v1.3.6 (the store OPTED OUT — PATCHES=""; the
# image-identity gate keeps the -test tag). The user's fast instrument: a
# few short queries on the testing serve read the coherence — the same-bits
# witness CANNOT hold here (no fork patches), the question is narrower: does
# v1.3.6 ITSELF serve coherent at our shape on both ranks? Coherent -> the
# defect rides OUR store's compose; degenerate -> the defect is upstream's
# or the config's, and the bisect pivots. The kill: the battery refuses to
# conclude anything from a window whose serve never came healthy.
if want plain136 && ! phase_done plain136; then
  log "=== plain136 (the v1.3.6 bisect arm A: the PRISTINE upstream v1.3.6"
  log "engine, no store; the short-query coherence read)"
  P="$OUT/33-plain136.md"; : > "$P"
  echo "# plain136 (v1.3.6 f56b1420f pristine — the store opted out;" \
    "the short-query coherence read)" >> "$P"
  log "plain136: explicit prepare (the fingerprint moved: no store + the" \
    "-test image)"
  PATCHES="" scripts/prepare.sh </dev/null >>"$LOG" 2>&1 || die \
    "plain136: the image rebuild (prepare) failed - see the log"
  echo "## the standing restart (the pristine v1.3.6 engine)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
  else
    echo "- the serve never came healthy - the battery VOID" >> "$P"
    touch "$OUT/.plain136.done"; die "plain136: the restart failed"
  fi
  # the short-query coherence read (the user's instrument: fast, not the
  # hardmode run) — four probes at four shapes, each must be coherent text
  short_query() {  # $1 tag, $2 the prompt, $3 max_tokens
    bf=$(mktemp /tmp/p136.XXXXXX.json)
    printf '{"model":"GLM-5.3-Flash-EXL3","messages":[{"role":"user",\n' > "$bf"
    printf '"content":%s}],"max_tokens":%s,"temperature":0}' \
      "$(python3 -c "import json,sys; print(json.dumps(sys.argv[1]))" "$2")" \
      "$3" >> "$bf"
    curl -sf -m 180 localhost:8001/v1/chat/completions \
      -H "Content-Type: application/json" -d @"$bf" \
      -o "$OUT/p136-$1.json" || true
    rm -f "$bf"
  }
  short_query identity "Reply with exactly: coherent" 256
  short_query reasoning "What is 17 * 23? Give just the number." 256
  short_query colors "Name three primary colors, one per line." 256
  short_query sea "Write one sentence about the sea." 512
  OUTDIR="$OUT" python3 - >> "$P" <<'PYQR'
import json, os
out = os.environ["OUTDIR"]
print("## the short-query coherence read")
allok = True
for tag in ("identity", "reasoning", "colors", "sea"):
    try:
        d = json.load(open(f"{out}/p136-{tag}.json"))
        m = d["choices"][0]["message"]
        c = m.get("content") or ""
        r = (m.get("reasoning_content") or "")[:80]
        ok = bool(c.strip())
        print(f"- {tag}: {'COHERENT' if ok else 'DEGENERATE/EMPTY'}"
              f" :: content={c[:80]!r} reasoning={r!r}")
    except Exception as e:
        ok = False
        print(f"- {tag}: FAILED :: {e}")
    allok = allok and ok
if allok:
    print("- VERDICT: the PRISTINE v1.3.6 serves COHERENT —"
          " the defect rides OUR store's compose")
else:
    print("- VERDICT: the PRISTINE v1.3.6 also DEGENERATES —"
          " the bisect pivots to upstream/config")
PYQR
  tail -8 "$P"
  touch "$OUT/.plain136.done"
fi

# ---------------------------------------------------------------------------
# phase: plain138 (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_bump-val.md carries the value gate). The bisect's
# arm A: PRISTINE upstream v1.3.6 (the store OPTED OUT — PATCHES=""; the
# image-identity gate keeps the -test tag). The user's fast instrument: a
# few short queries on the testing serve read the coherence — the same-bits
# witness CANNOT hold here (no fork patches), the question is narrower: does
# v1.3.6 ITSELF serve coherent at our shape on both ranks? Coherent -> the
# defect rides OUR store's compose; degenerate -> the defect is upstream's
# or the config's, and the bisect pivots. The kill: the battery refuses to
# conclude anything from a window whose serve never came healthy.
if want plain138 && ! phase_done plain138; then
  log "=== plain138 (the v1.3.8 bisect arm A: the PRISTINE upstream v1.3.8"
  log "engine, no store; the short-query coherence read)"
  P="$OUT/33-plain138.md"; : > "$P"
  echo "# plain138 (v1.3.8 fb00ac31 pristine — the store opted out;" \
    "the short-query coherence read)" >> "$P"
  log "plain138: explicit prepare (the fingerprint moved: no store + the" \
    "-test image)"
  PATCHES="" scripts/prepare.sh </dev/null >>"$LOG" 2>&1 || die \
    "plain138: the image rebuild (prepare) failed - see the log"
  echo "## the standing restart (the pristine v1.3.6 engine)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
  else
    echo "- the serve never came healthy - the battery VOID" >> "$P"
    touch "$OUT/.plain138.done"; die "plain138: the restart failed"
  fi
  # the short-query coherence read (the user's instrument: fast, not the
  # hardmode run) — four probes at four shapes, each must be coherent text
  short_query() {  # $1 tag, $2 the prompt, $3 max_tokens
    bf=$(mktemp /tmp/p138.XXXXXX.json)
    printf '{"model":"GLM-5.3-Flash-EXL3","messages":[{"role":"user",\n' > "$bf"
    printf '"content":%s}],"max_tokens":%s,"temperature":0}' \
      "$(python3 -c "import json,sys; print(json.dumps(sys.argv[1]))" "$2")" \
      "$3" >> "$bf"
    curl -sf -m 180 localhost:8001/v1/chat/completions \
      -H "Content-Type: application/json" -d @"$bf" \
      -o "$OUT/p138-$1.json" || true
    rm -f "$bf"
  }
  short_query identity "Reply with exactly: coherent" 256
  short_query reasoning "What is 17 * 23? Give just the number." 256
  short_query colors "Name three primary colors, one per line." 256
  short_query sea "Write one sentence about the sea." 512
  OUTDIR="$OUT" python3 - >> "$P" <<'PYQR'
import json, os
out = os.environ["OUTDIR"]
print("## the short-query coherence read")
allok = True
for tag in ("identity", "reasoning", "colors", "sea"):
    try:
        d = json.load(open(f"{out}/p138-{tag}.json"))
        m = d["choices"][0]["message"]
        c = m.get("content") or ""
        r = (m.get("reasoning_content") or "")[:80]
        ok = bool(c.strip())
        print(f"- {tag}: {'COHERENT' if ok else 'DEGENERATE/EMPTY'}"
              f" :: content={c[:80]!r} reasoning={r!r}")
    except Exception as e:
        ok = False
        print(f"- {tag}: FAILED :: {e}")
    allok = allok and ok
if allok:
    print("- VERDICT: the PRISTINE v1.3.8 serves COHERENT —"
          " the defect rides OUR store's compose")
else:
    print("- VERDICT: the PRISTINE v1.3.8 also DEGENERATES —"
          " the bisect pivots to upstream/config")
PYQR
  tail -8 "$P"
  touch "$OUT/.plain138.done"
fi

# ---------------------------------------------------------------------------
# phase: knob138 (SESSION-SPECIFIC; retires with the receipt — the #5679
# restore-knob bisect after plain138's verdict). The PRISTINE v1.3.8 engine
# DEGENERATES on our checkpoint (campaign-20261202-125123: all four probes
# loop in reasoning with empty content) — the bisect pivots upstream-side.
# The prime suspects are v1.3.8's DEFAULT-ON decode-sum changes on our class:
# #5679's fused RoCE gather post (f8efd2e7b) and the shared-expert overlap
# with the direct FP32 slot rows (c17cf159d). Both carry the release's own
# restore knobs: TF_GLM_GATHER_POST=0 and TF_GLM_SHARED_EXPERT=0. This arm
# runs the PRISTINE engine with BOTH restore knobs off — coherent means the
# #5679 pair carries the defect (the bump can stage with the old paths as
# site config, or upstream gets the report); still degenerate means the
# defect rides the other v1.3.7/8 candidates (the 32-member tiles, the MT
# warp_tiles, the ldg_at refactor, the #5256 load-read change) and the next
# arm splits those. No store, no bench (the loop makes the bench hang).
# ---------------------------------------------------------------------------
if want knob138 && ! phase_done knob138; then
  log "=== knob138 (the pristine v1.3.8 + the #5679 restore knobs off;"
  log "the short-query coherence read)"
  P="$OUT/34-knob138.md"; : > "$P"
  echo "# knob138 (v1.3.8 fb00ac31 pristine + TF_GLM_GATHER_POST=0" \
    "TF_GLM_SHARED_EXPERT=0 — the #5679 restore-knob bisect;" \
    "the short-query coherence read)" >> "$P"
  log "knob138: explicit prepare (the fingerprint moved: no store + the" \
    "-test image)"
  PATCHES="" scripts/prepare.sh </dev/null >>"$LOG" 2>&1 || die \
    "knob138: the image rebuild (prepare) failed - see the log"
  echo "## the standing restart (the pristine v1.3.8 + the restore knobs)" \
    >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
  else
    echo "- the serve never came healthy - the arm VOID" >> "$P"
    touch "$OUT/.knob138.done"; die "knob138: the restart failed"
  fi
  short_query() {  # $1 tag, $2 the prompt, $3 max_tokens
    local bf
    bf=$(mktemp /tmp/k138.XXXXXX.json)
    printf '{"model":"GLM-5.3-Flash-EXL3","messages":[{"role":"user",\n' > "$bf"
    printf '"content":%s}],"max_tokens":%s,"temperature":0}' \
      "$(python3 -c "import json,sys; print(json.dumps(sys.argv[1]))" "$2")" \
      "$3" >> "$bf"
    curl -sf -m 180 localhost:8001/v1/chat/completions \
      -H "Content-Type: application/json" -d @"$bf" \
      -o "$OUT/k138-$1.json" || true
    rm -f "$bf"
  }
  short_query identity "Reply with exactly: coherent" 256
  short_query reasoning "What is 17 * 23? Give just the number." 256
  short_query colors "Name three primary colors, one per line." 256
  short_query sea "Write one sentence about the sea." 512
  OUTDIR="$OUT" python3 - >> "$P" <<'PYQR'
import json, os
out = os.environ["OUTDIR"]
print("## the short-query coherence read")
allok = True
for tag in ("identity", "reasoning", "colors", "sea"):
    try:
        d = json.load(open(f"{out}/k138-{tag}.json"))
        m = d["choices"][0]["message"]
        c = m.get("content") or ""
        r = (m.get("reasoning_content") or "")[:80]
        ok = bool(c.strip())
        print(f"- {tag}: {'COHERENT' if ok else 'DEGENERATE/EMPTY'}"
              f" :: content={c[:80]!r} reasoning={r!r}")
    except Exception as e:
        ok = False
        print(f"- {tag}: FAILED :: {e}")
    allok = allok and ok
if allok:
    print("- VERDICT: the #5679 restore knobs RESTORE coherence — the defect"
          " rides the fused gather post or the shared-expert overlap; the"
          " bump stages with the old paths as site config (the knobs in"
          " local.sh), and the upstream report names both")
else:
    print("- VERDICT: still degenerate with the #5679 knobs off — the defect"
          " rides the other v1.3.7/8 candidates; the next arm splits the"
          " EXL3 kernel surface (the 32-member tiles / the MT warp_tiles /"
          " the ldg_at refactor) via the fork's own TF_EXL3_* knobs")
PYQR
  touch "$OUT/.knob138.done"
fi

# ---------------------------------------------------------------------------
# phase: knob138b (SESSION-SPECIFIC; retires with the receipt — the #5679
# restore-knob bisect after plain138's verdict). The PRISTINE v1.3.8 engine
# DEGENERATES on our checkpoint (campaign-20261202-125123: all four probes
# loop in reasoning with empty content) — the bisect pivots upstream-side.
# The prime suspects are v1.3.8's DEFAULT-ON decode-sum changes on our class:
# #5679's fused RoCE gather post (f8efd2e7b) and the shared-expert overlap
# with the direct FP32 slot rows (c17cf159d). Both carry the release's own
# restore knobs: TF_GLM_GATHER_POST=0 and TF_GLM_SHARED_EXPERT=0. This arm
# runs the PRISTINE engine with BOTH restore knobs off — coherent means the
# #5679 pair carries the defect (the bump can stage with the old paths as
# site config, or upstream gets the report); still degenerate means the
# defect rides the other v1.3.7/8 candidates (the 32-member tiles, the MT
# warp_tiles, the ldg_at refactor, the #5256 load-read change) and the next
# arm splits those. No store, no bench (the loop makes the bench hang).
# ---------------------------------------------------------------------------
if want knob138b && ! phase_done knob138b; then
  log "=== knob138b (the pristine v1.3.8 + the #5679 SEPARATOR:"
  log "the gather-post knob alone; the short-query coherence read)"
  P="$OUT/34-knob138b.md"; : > "$P"
  echo "# knob138b (v1.3.8 fb00ac31 pristine + TF_GLM_GATHER_POST=0" \
    "— the #5679 SEPARATOR: the gather-post knob alone;" \
    "the short-query coherence read)" >> "$P"
  log "knob138b: explicit prepare (the fingerprint moved: no store + the" \
    "-test image)"
  PATCHES="" scripts/prepare.sh </dev/null >>"$LOG" 2>&1 || die \
    "knob138b: the image rebuild (prepare) failed - see the log"
  echo "## the standing restart (the pristine v1.3.8 + the restore knobs)" \
    >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
  else
    echo "- the serve never came healthy - the arm VOID" >> "$P"
    touch "$OUT/.knob138b.done"; die "knob138b: the restart failed"
  fi
  short_query() {  # $1 tag, $2 the prompt, $3 max_tokens
    local bf
    bf=$(mktemp /tmp/k138.XXXXXX.json)
    printf '{"model":"GLM-5.3-Flash-EXL3","messages":[{"role":"user",\n' > "$bf"
    printf '"content":%s}],"max_tokens":%s,"temperature":0}' \
      "$(python3 -c "import json,sys; print(json.dumps(sys.argv[1]))" "$2")" \
      "$3" >> "$bf"
    curl -sf -m 180 localhost:8001/v1/chat/completions \
      -H "Content-Type: application/json" -d @"$bf" \
      -o "$OUT/k138b-$1.json" || true
    rm -f "$bf"
  }
  short_query identity "Reply with exactly: coherent" 256
  short_query reasoning "What is 17 * 23? Give just the number." 256
  short_query colors "Name three primary colors, one per line." 256
  short_query sea "Write one sentence about the sea." 512
  OUTDIR="$OUT" python3 - >> "$P" <<'PYQR'
import json, os
out = os.environ["OUTDIR"]
print("## the short-query coherence read")
allok = True
for tag in ("identity", "reasoning", "colors", "sea"):
    try:
        d = json.load(open(f"{out}/k138b-{tag}.json"))
        m = d["choices"][0]["message"]
        c = m.get("content") or ""
        r = (m.get("reasoning_content") or "")[:80]
        ok = bool(c.strip())
        print(f"- {tag}: {'COHERENT' if ok else 'DEGENERATE/EMPTY'}"
              f" :: content={c[:80]!r} reasoning={r!r}")
    except Exception as e:
        ok = False
        print(f"- {tag}: FAILED :: {e}")
    allok = allok and ok
if allok:
    print("- VERDICT: the gather-post knob ALONE restores coherence —"
          " the defect rides the fused RoCE gather post (f8efd2e7b);"
          " the shared-expert overlap (c17cf159d) is exonerated and can"
          " ride default-on; the bump stages with the gather-post old"
          " path as site config (the knob in local.sh), and the upstream"
          " report names the fused tail")
else:
    print("- VERDICT: still degenerate with the gather-post knob alone"
          " off — the defect rides the shared-expert overlap (c17cf159d),"
          " or BOTH carriers interact; the next arm splits the two")
PYQR
  touch "$OUT/.knob138b.done"
fi


# ---------------------------------------------------------------------------
# phase: half136a (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_bisect136.md carries the value gate). The bisect's
# arm B: the store's FIRST HALF (001-008: the absorb-mma port, the exl3p
# prompt rework, the fp8-pages marriage, packed-s2, the meta-only members,
# loaddirect — the four hand-merged members' first contacts). The fast
# instrument: the four short-query coherence probes (the plain136 shape).
# Coherent -> the defect rides the SECOND half (009-018); degenerate -> the
# defect rides the first half, and arm C halves again within it.
if want half136a && ! phase_done half136a; then
  log "=== half136a (the bisect's arm B: the store's first half, 001-008)"
  P="$OUT/33-half136a.md"; : > "$P"
  echo "# half136a (v1.3.6 f56b1420f + the store's first half 001-008;" \
    "the short-query coherence read)" >> "$P"
  echo "- the bisect: arm A (pristine) was COHERENT — the defect rides" \
    "the store; this arm halves it" >> "$P"
  log "half136a: prepare with the half-store (the first eight members)"
  HALFSTORE="001-absorb-mma.patch 002-exl3prompt.patch 003-fp8-pages.patch \
004-packed-s2.patch 005-pagerows-fix.patch 006-selist-fix.patch \
007-attnfetch8.patch 008-loaddirect.patch"
  PATCHES="$HALFSTORE" scripts/prepare.sh </dev/null >>"$LOG" 2>&1 || die \
    "half136a: the image rebuild (prepare) failed - see the log"
  echo "## the standing restart (v1.3.6 + the store's first half)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
  else
    echo "- the serve never came healthy - the battery VOID" >> "$P"
    touch "$OUT/.half136a.done"; die "half136a: the restart failed"
  fi
  # the four short-query probes (the plain136 shape)
  short_query() {  # $1 tag, $2 the prompt, $3 max_tokens
    bf=$(mktemp /tmp/h136.XXXXXX.json)
    printf '{"model":"GLM-5.3-Flash-EXL3","messages":[{"role":"user",\n' > "$bf"
    printf '"content":%s}],"max_tokens":%s,"temperature":0}' \
      "$(python3 -c "import json,sys; print(json.dumps(sys.argv[1]))" "$2")" \
      "$3" >> "$bf"
    curl -sf -m 180 localhost:8001/v1/chat/completions \
      -H "Content-Type: application/json" -d @"$bf" \
      -o "$OUT/h136a-$1.json" || true
    rm -f "$bf"
  }
  short_query identity "Reply with exactly: coherent" 256
  short_query reasoning "What is 17 * 23? Give just the number." 256
  short_query colors "Name three primary colors, one per line." 256
  short_query sea "Write one sentence about the sea." 512
  OUTDIR="$OUT" python3 - >> "$P" <<'PYHR'
import json, os
out = os.environ["OUTDIR"]
print("## the short-query coherence read")
allok = True
for tag in ("identity", "reasoning", "colors", "sea"):
    try:
        d = json.load(open(f"{out}/h136a-{tag}.json"))
        m = d["choices"][0]["message"]
        c = m.get("content") or ""
        r = (m.get("reasoning_content") or "")[:80]
        ok = bool(c.strip())
        print(f"- {tag}: {'COHERENT' if ok else 'DEGENERATE/EMPTY'}"
              f" :: content={c[:80]!r} reasoning={r!r}")
    except Exception as e:
        ok = False
        print(f"- {tag}: FAILED :: {e}")
    allok = allok and ok
if allok:
    print("- VERDICT: the FIRST HALF (001-008) is CLEAN — the defect rides"
          " the SECOND half (009-018)")
else:
    print("- VERDICT: the FIRST HALF CARRIES the defect — arm C halves"
          " within 001-008")
PYHR
  tail -8 "$P"
  touch "$OUT/.half136a.done"
fi

# ---------------------------------------------------------------------------
# phase: knob136 (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_bisect136.md carries the value gate). The bisect's
# arm C: the knob bisect on the FULL composed stack (one image, no
# re-prepare per arm — the fork knobs resolve the classic paths, each
# receipted bit-identical on the v1.3.5 ground). The short-query probes
# separate: coherent-off => that member's fused path carries the defect
# (the suspect list narrows to one member); degenerate-off => the member's
# BASE content (not its knob) carries it. Order: the four hand-merged
# members' knobs first (003's KV8? none; 002's EXL3P; 009's SHARED_SIDE;
# 012's MOE_FUSE; then the port chain PDL/SHFL/MM_P2).
if want knob136 && ! phase_done knob136; then
  log "=== knob136 (the bisect's arm C: the fork knobs off, one at a time)"
  P="$OUT/34-knob136.md"; : > "$P"
  echo "# knob136 (v1.3.6 f56b1420f + the full store; the fork knobs" \
    "turned off one at a time — the classic paths)" >> "$P"
  echo "- the bisect ground: arm A (pristine) COHERENT, arm B (001-008)" \
    "pending; this arm reads the knob surface on the full stack" >> "$P"
  probe_arm() {  # $1 the arm name, the env pairs from $2 on
    local arm="$1"; shift
    log "knob136: restarting the arm $arm with $*"
    if ! restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 "$@"; then
      echo "- arm $1: the restart REFUSED (the arm void)" >> "$P"
      return 1
    fi
    local tag
    for tag in identity reasoning; do
      bf=$(mktemp /tmp/k136.XXXXXX.json)
      printf '{"model":"GLM-5.3-Flash-EXL3","messages":[{"role":"user",\n' \
        > "$bf"
      printf '"content":"%s"}],"max_tokens":256,"temperature":0}' \
        "Reply with exactly: coherent" >> "$bf"
      local try rc=0
      for try in 1 2 3; do
        if curl -sSf -m 180 localhost:8001/v1/chat/completions \
          -H "Content-Type: application/json" -d @"$bf" \
          -o "$OUT/k136-$arm-identity.json" \
          2>"$OUT/k136-$arm-curl.err"; then
          rc=0; break
        fi
        rc=$?
        echo "- arm $arm: the probe's curl try $try failed:" \
          "$(tail -1 "$OUT/k136-$arm-curl.err")" >> "$P"
        sleep 5
      done
      rm -f "$OUT/k136-$arm-curl.err"
      if [ "$rc" != "0" ]; then
        echo "- arm $arm: the probe's curl FAILED after 3 tries — the" \
          "arm is VOID, no verdict from a dead value leg" >> "$P"
      fi
      rm -f "$bf"
      break
    done
    OUTTAG="$arm" OUTDIR="$OUT" python3 - >> "$P" <<'PYKR'
import json, os
out, tag = os.environ["OUTDIR"], os.environ["OUTTAG"]
try:
    d = json.load(open(f"{out}/k136-{tag}-identity.json"))
    m = d["choices"][0]["message"]
    c = m.get("content") or ""
    r = (m.get("reasoning_content") or "")[:80]
    ok = bool(c.strip())
    print(f"- arm {tag}: {'COHERENT' if ok else 'DEGENERATE/EMPTY'}"
          f" :: content={c[:80]!r} reasoning={r!r}")
except Exception as e:
    print(f"- arm {tag}: FAILED :: {e}")
PYKR
  }
  probe_arm moefuse-off TF_GLM_MOE_FUSE=0
  probe_arm sharedside-off TF_GLM_SHARED_SIDE=0
  probe_arm exl3p-off TF_GLM_EXL3P=0
  probe_arm all-classic TF_GLM_MOE_FUSE=0 TF_GLM_SHARED_SIDE=0 \
    TF_GLM_EXL3P=0 TF_EXL3_PDL=0 TF_EXL3_SHFL=0 TF_GLM_MM_P2=0
  echo "- READ: the first COHERENT arm names its member's fused path;" \
    "all DEGENERATE => the defect is in the members' base content" \
    "(the half-store bisect continues)" >> "$P"
  tail -10 "$P"
  touch "$OUT/.knob136.done"
fi

# phase: v136val (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_v136val.md carries the value gate). The v1.3.6
# bump: the engine is v1.3.6 (f56b1420f, released 2026-11-22 17:51 UTC,
# 362 commits past v1.3.6). The release's value candidates for our
# shape: #4493/#4619's TF_GLM_PAIR_EXPERTS=1 (opt-in, the release's own
# claimed +15%/+5% prompts at 2K/8K/32K on two GB10s — NOT measured
# here; the pairexval A/B window follows a QUALIFIED base), #4499's
# prefill skips, #4427's cached-page startup budget (the walls row the
# witness), #3659's TF_GLM_MOE_DIRECT (opt-in, bit-equal — composed
# beside the fused-select ground). The fork ground held: the fp8-pages
# marriage stays (upstream STILL refuses fp8-on-pages), the exl3p NBA
# ground primary at 4 bits, the fused-select group stays; the
# fingerprint layout 23 carries pair_experts beside numerics/
# draft_split. The rebase: four members + the bisect's two fixes under the
# state-machine discipline; 011's body retired EMPTY (its value-aware
# closer rode the 010 regen — the tool-parse module split collapsed the
# shared file set); the round-trip PROVEN byte-exact (pristine v1.3.6 +
# the store = the composed tree 1c599da60, ZERO diffs). The head's pin
# flipped BEFORE the launch (the two-gate rule). The gates: the
# same-bits greedy witness 80cc3802… IDENTICAL (the NINTH -> TENTH
# bump), the §2 content gates, hardmode 94 on the 3.1.0 frame (must
# HOLD), the vision 4/4, the walls in band, the pool line. THE VALUE
# BRACKET rides order-matched (the steady-state decode probe
# default(1) -> default(2)): in-band both sides -> no row move (the row
# stands at the round-157 PDL mean 77.3). ANY gate FAIL holds the pin
# at v1.3.6 until understood; the promotion sync follows a QUALIFIED
# verdict.
# ---------------------------------------------------------------------------
if want v136val && ! phase_done v136val; then
  log "=== v136val (the v1.3.6 bump: the long-prompt step sharing / the"
  log "leader join / the resume skip release; the value bracket rides)"
  P="$OUT/32-v136val.md"; : > "$P"
  echo "# v136val (v1.3.6 f56b1420f + the re-anchored 17-member store;" \
    "the value bracket: the steady-state decode default(1) -> default(2))" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v136val.md" >> "$P"
  log "v136val: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v136val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.3.6 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot (the video-library note" \
      "excluded): ${N:-0}" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 | grep -i "malformed\|BadSetting" \
      | head -3 >> "$P" || true
    req_file "$OUT/v136-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v136-req.json" > "$OUT/v136-greedy.json" || true
    SHA=$(content_sha "$OUT/v136-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v136val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v136 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    || true
  echo "## hardmode (94 must HOLD on the 3.1.0 frame; --parallel 2)" \
    >> "$P"
  mkdir -p "$OUT/v134hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v136val" --output-dir "$OUT/v134hm" --parallel 2 \
    --json-file "$OUT/v134hm/hm.json" > "$OUT/v134hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v134hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v134hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v134vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v134vision/vision.json" > "$OUT/v134vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v134vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v134_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v134d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v136-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v136-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm (already serving)" >> "$P"
  v134_decode_cell def1
  log "v136val: the default(2) arm (the bracket's close)"
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "### the default(2) arm (the bracket's close)" >> "$P"
    v134_decode_cell def2
  else
    echo "- the default(2) arm's restart REFUSED" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
  fi
  echo "## the timed load walls (the loading row's re-take on v1.3.6)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the 3.1.0 frame (94)" \
    "+ the vision 4/4 + the walls in band = the v1.3.6 bump QUALIFIES" \
    "(the pin moves to f56b1420f; the promotion sync follows; the" \
    "release watch's PIN_TAG moves). THE VALUE READ: the steady-state" \
    "probe beyond the ±5% order-matched band with both bracket arms" \
    "agreeing = the decode row re-dates (the receipt names the lever;" \
    "a CLAIM needs a follow-up knob A/B — this battery cannot" \
    "separate #3486 from #3693); in-band = no row move, the question" \
    "closes; ANY gate FAIL holds the pin at v1.3.6 until understood" \
    >> "$P"
  touch "$OUT/.v136val.done"
fi
# ---------------------------------------------------------------------------
# keepseqval RETIRED (2026-11-27): the keep-seqs bracket completed and
# CLOSED WITHOUT ADOPTION (campaign-20261127-150052 — the fourth attempt;
# the first three voided on the probe-body bug, the un-passable witness
# comparison, and the os.argv slip — each receipted). THE READS: the
# witness 80cc3802 reproduced on BOTH fresh-serve arms (the knob is
# bit-safe in substance; the def1 arm's markdown-wrapper difference is
# serve-generation noise, receipted as such), and the value cells moved
# NOTHING (the warm turns 5/4/4 s; the steady-state decode flat — the
# no-allocation lever buys nothing measurable at our shape). The knob
# stays default-off; the receipt lives in
# results/campaign-20261127-150052/35-keepseqval.md; the instrument
# notes for any future bracket: the decode cells record their wall time
# (tok/s); the same-bits read compares substance.
# ---------------------------------------------------------------------------
# agenttraffic RETIRED (2026-11-27): the reproduce probe CLEAN — the
# close-token failure class is NOT live on our line (campaign-20261127-
# 161234: three agent-shaped turns at greedy, all finish=stop, no
# close-marker-as-text, no second-turn shape). The brief's kill criterion
# fired: the EXTRA_EOS port is DROPPED, one probe spent. The template's
# stop semantics on our line differ from the kit the class was found on.
# The instrument finding: the greedy content's markdown wrapper varies
# serve-to-serve at temperature 0 regardless of serve age — the
# cross-bump witness works because the BATTERY's serve+probe context is
# identical across bumps, not because the prompt determines the form.
# The watch triggers (the agent-loop tool-call / double-turn failures on
# our line) live in docs/STAGE_BRIEF_agent-traffic.md.

# phase: v137val (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_bump137.md carries the value gate). The v1.3.7
# bump: the engine is v1.3.7 (b33665493, released 2026-11-27 22:51Z,
# 355 commits past v1.3.6). The release carries for our line: the PDL
# launch guard (#5381 — the crash-class defense our rounds 163-164
# chased, now upstream-enforced at launch time), the #5256 GLM load
# read-ahead prefix fix, the TFQ3 records consolidation (#5281), the
# EXL3 grouped-kernel 32-member tiles + the softcapped epilogue (the
# EXISTING instantiations compile to the same SASS — upstream's own
# claim; our greedy witness is the check), the router-tiles 32-bit-word
# PTX stability (#5360), the TF_CUDA_SCHED knob (opt-in, default off),
# and the prompt-cache pressure reporting (#5312). The release's own
# GB10 read: GLM-5.3-Flash NVFP4 at TP=2 within 0.7% — the perf
# expectation is FLAT; the value is the guard class + the load fix +
# release currency. The fork ground held: the fp8-pages marriage stays
# (upstream STILL refuses fp8-on-pages), the exl3p NBA ground primary
# at 4 bits, the fused-select group stays; the store's members whose
# regions upstream touched re-cut (002/003/012 + the replay chain).
# The fingerprint layout 23 carries pair_experts beside numerics/
# draft_split. The rebase: four members + the bisect's two fixes under the
# state-machine discipline; 011's body retired EMPTY (its value-aware
# closer rode the 010 regen — the tool-parse module split collapsed the
# shared file set); the round-trip PROVEN byte-exact (pristine v1.3.7 +
# the store = the composed tree 1c599da60, ZERO diffs). The head's pin
# flipped BEFORE the launch (the two-gate rule). The gates: the
# same-bits greedy witness 80cc3802… IDENTICAL (the NINTH -> TENTH
# bump), the §2 content gates, hardmode 94 on the 3.1.0 frame (must
# HOLD), the vision 4/4, the walls in band, the pool line. THE VALUE
# BRACKET rides order-matched (the steady-state decode probe
# default(1) -> default(2)): in-band both sides -> no row move (the row
# stands at the round-157 PDL mean 77.3). ANY gate FAIL holds the pin
# at v1.3.7 until understood; the promotion sync follows a QUALIFIED
# verdict.
# ---------------------------------------------------------------------------
if want v137val && ! phase_done v137val; then
  log "=== v137val (the v1.3.7 bump: the long-prompt step sharing / the"
  log "leader join / the resume skip release; the value bracket rides)"
  P="$OUT/32-v137val.md"; : > "$P"
  echo "# v137val (v1.3.7 b33665493 + the re-anchored 17-member store;" \
    "the value bracket: the steady-state decode default(1) -> default(2))" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v137val.md" >> "$P"
  log "v137val: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v137val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.3.7 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot (the video-library note" \
      "excluded): ${N:-0}" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 | grep -i "malformed\|BadSetting" \
      | head -3 >> "$P" || true
    req_file "$OUT/v137-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v137-req.json" > "$OUT/v137-greedy.json" || true
    SHA=$(content_sha "$OUT/v137-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v137val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v137 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    || true
  echo "## hardmode (94 must HOLD on the 3.1.0 frame; --parallel 2)" \
    >> "$P"
  mkdir -p "$OUT/v134hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v137val" --output-dir "$OUT/v134hm" --parallel 2 \
    --json-file "$OUT/v134hm/hm.json" > "$OUT/v134hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v134hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v134hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v134vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v134vision/vision.json" > "$OUT/v134vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v134vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v134_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v134d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v137-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v137-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm (already serving)" >> "$P"
  v134_decode_cell def1
  log "v137val: the default(2) arm (the bracket's close)"
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "### the default(2) arm (the bracket's close)" >> "$P"
    v134_decode_cell def2
  else
    echo "- the default(2) arm's restart REFUSED" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
  fi
  echo "## the timed load walls (the loading row's re-take on v1.3.7)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the 3.1.0 frame (94)" \
    "+ the vision 4/4 + the walls in band = the v1.3.7 bump QUALIFIES" \
    "(the pin moves to b33665493; the promotion sync follows; the" \
    "release watch's PIN_TAG moves). THE VALUE READ: the steady-state" \
    "probe beyond the ±5% order-matched band with both bracket arms" \
    "agreeing = the decode row re-dates (the receipt names the lever;" \
    "a CLAIM needs a follow-up knob A/B — this battery cannot" \
    "separate #3486 from #3693); in-band = no row move, the question" \
    "closes; ANY gate FAIL holds the pin at v1.3.7 until understood" \
    >> "$P"
  touch "$OUT/.v137val.done"
fi

# ---------------------------------------------------------------------------
# phase: v138val (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_bump138.md carries the value gate). The v1.3.8
# bump: the engine is v1.3.8 (fb00ac31, released 2026-12-02, 1,483 commits
# past v1.3.6). The release carries for our line: the multi-host rank
# authentication (#3041 — REQUIRED for our TP=2 two-host pair; the start
# scripts carry the rank secret file), the GLM TP2 RoCE gather fusion +
# the shared-expert side stream with the old-path restore knobs (#5679 —
# a DEFAULT-ON change on our class; the battery's decode row is the value
# question), the routed-TFQ3 TP surface (#5558), the prompt-cache
# why-line metrics (#3703). The old expected headlines (#2843/#2856/
# #3064) are still not in the tag. The v1.3.7 bump was KILLED at void #6
# (the compose's provenance broken at depth) — this bump re-stages
# v1.3.6 -> v1.3.8 directly: the compose via merge-file with the true
# base, the store re-cut against the build's own base (the tag), the
# independent replay verify clean and byte-exact. The fork ground held:
# the fp8-pages marriage stays, the exl3p NBA ground primary at 4 bits,
# the fused-select group stays, the fork's knobs (TF_GLM_MOE_FUSE,
# TF_GLM_ABSORB_MMA, TF_GLM_SHARED_SIDE) ride the union.
# The gates: the same-bits greedy witness 80cc3802... IDENTICAL (the
# TWELFTH -> THIRTEENTH bump), the section-2 content gates, hardmode 94
# on the 3.1.0 frame (must HOLD), the vision 4/4, the walls in band, the
# pool line. The value bracket rides order-matched (the steady-state
# decode probe default(1) -> default(2)): in-band both sides -> no row
# move (the row stands at the round-157 PDL mean 77.3). ANY gate FAIL
# holds the pin at v1.3.6 until understood; the promotion sync follows a
# QUALIFIED verdict.
# ---------------------------------------------------------------------------
if want v138val && ! phase_done v138val; then
  log "=== v138val (the v1.3.8 bump: the multi-host rank auth + the"
  log "gather fusion + the shared-side promotion; the value bracket rides)"
  P="$OUT/32-v138val.md"; : > "$P"
  echo "# v138val (v1.3.8 fb00ac31 + the re-anchored 17-member store;" \
    "the value bracket: the steady-state decode default(1) -> default(2))" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_bump138.md" >> "$P"
  log "v138val: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v138val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.3.8 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v138-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v138-req.json" > "$OUT/v138-greedy.json" || true
    SHA=$(content_sha "$OUT/v138-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v138val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v138 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    || true
  echo "## hardmode (94 must HOLD on the 3.1.0 frame; --parallel 2)" \
    >> "$P"
  mkdir -p "$OUT/v138hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v138val" --output-dir "$OUT/v138hm" --parallel 2 \
    --json-file "$OUT/v138hm/hm.json" > "$OUT/v138hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v138hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v138hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v138vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v138vision/vision.json" > "$OUT/v138vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v138vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v138_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v138d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v138-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v138-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm" >> "$P"
  v138_decode_cell def1
  echo "### the default(2) arm (the bracket's close)" >> "$P"
  v138_decode_cell def2
  echo "## the timed load walls (the loading row's re-take on v1.3.8)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the 3.1.0 frame (94)" \
    "+ the vision 4/4 + the walls in band = the v1.3.8 bump QUALIFIES" \
    "(the pin moves to fb00ac31; the promotion sync follows; the" \
    "release watch's PIN_TAG moves). THE VALUE READ: the steady-state" \
    "probe beyond the ±5% order-matched band with both bracket arms" \
    "agreeing = the decode row re-dates; in-band = no row move, the" \
    "question closes; ANY gate FAIL holds the pin at v1.3.6 until" \
    "understood" >> "$P"
  touch "$OUT/.v138val.done"
fi
if want v1310val && ! phase_done v1310val; then
  log "=== v1310val (the fifteenth bump: v1.3.10, two releases in one"
  log "rebase — the graphs path + the per-rank load prefetch arrive;" \
    "the value bracket rides)"
  P="$OUT/32-v1310val.md"; : > "$P"
  echo "# v1310val (v1.3.10 45aae07be + the re-anchored 17-member store;" \
    "the value bracket: the steady-state decode default(1) -> default(2))" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_bump138.md" >> "$P"
  log "v1310val: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v1310val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.3.10 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v1310-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v1310-req.json" > "$OUT/v1310-greedy.json" || true
    SHA=$(content_sha "$OUT/v1310-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v1310val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v138 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v138hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v1310val" --output-dir "$OUT/v138hm" --parallel 2 \
    --json-file "$OUT/v138hm/hm.json" > "$OUT/v138hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v138hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v138hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v138vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v138vision/vision.json" > "$OUT/v138vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v138vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v138_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v1310d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v1310-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v1310-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm" >> "$P"
  v138_decode_cell def1
  echo "### the default(2) arm (the bracket's close)" >> "$P"
  v138_decode_cell def2
  echo "## the timed load walls (the loading row's re-take on" \
    "v1.3.10; the #5455 per-rank prefetch may move them)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the v3.2.0 frame" \
    "+ the vision 4/4 + the walls in band = the fifteenth bump QUALIFIES" \
    "(the pin holds at 45aae07be; the promotion sync follows; the" \
    "release watch's PIN_TAG moves). THE VALUE READ: the steady-state" \
    "probe beyond the ±5% order-matched band with both bracket arms" \
    "agreeing = the decode row re-dates; in-band = no row move, the" \
    "question closes; ANY gate FAIL holds the pin at v1.3.8 until" \
    "understood" >> "$P"
  touch "$OUT/.v1310val.done"
fi
if want v142val && ! phase_done v142val; then
  log "=== v142val (the eighteenth bump: v1.4.2 — #6250's fp8-pages"
  log "marriage goes upstream-native; the re-anchored store rides; the" \
    "value bracket rides)"
  P="$OUT/32-v142val.md"; : > "$P"
  echo "# v142val (v1.4.2 4781e283 + the re-anchored store + the" \
    "023-launchsync instrument inert; the value bracket: the" \
    "steady-state decode default(1) -> default(2))" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_bump142.md" >> "$P"
  echo "- the carry-forward set: #6975 admission refusals (the giant-cell" \
    "surface's first upstream change since the round-201 bisect)," \
    "float32 repetition_penalty (#3020), #2856 batched MTP drafts;" \
    "TF_GLM_INDEX_SHARE (#7060) stays OFF (knobs-qual candidate)" >> "$P"
  log "v142val: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v142val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.2 engine + the re-anchored" \
    "store + the inert instrument)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v142-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v142-req.json" > "$OUT/v142-greedy.json" || true
    SHA=$(content_sha "$OUT/v142-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v142val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v142 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v142hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v142val" --output-dir "$OUT/v142hm" --parallel 2 \
    --json-file "$OUT/v142hm/hm.json" > "$OUT/v142hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v142hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v142hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v142vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v142vision/vision.json" > "$OUT/v142vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v142vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v142_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v142d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v142-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v142-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm" >> "$P"
  v142_decode_cell def1
  echo "### the default(2) arm (the bracket's close)" >> "$P"
  v142_decode_cell def2
  echo "## the timed load walls (the loading row's re-take on" \
    "v1.3.10; the #5455 per-rank prefetch may move them)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the v3.2.0 frame" \
    "+ the vision 4/4 + the walls in band = the seventeenth bump" \
    "QUALIFIES (the pin moves to 2ff9f5c33; the promotion sync" \
    "follows; the release watch's PIN_TAG moves). THE VALUE READ: the" \
    "steady-state probe beyond the ±5% order-matched band with both" \
    "bracket arms agreeing = the decode row re-dates; in-band = no row" \
    "move, the question closes; ANY gate FAIL holds the pin at" \
    "ebc4d296e until understood" >> "$P"
  touch "$OUT/.v142val.done"
fi

if want v143val && ! phase_done v143val; then
  log "=== v143val (the nineteenth bump: v1.4.3 d3229b7fd6 — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v143val.md"; : > "$P"
  echo "# v143val (v1.4.3 d3229b7fd6 + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v143val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v143val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v143val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v143-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v143-req.json" > "$OUT/v143-greedy.json" || true
    SHA=$(content_sha "$OUT/v143-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v143val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v143 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v143hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v143val" --output-dir "$OUT/v143hm" --parallel 2 \
    --json-file "$OUT/v143hm/hm.json" > "$OUT/v143hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v143hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v143vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v143vision/vision.json" > "$OUT/v143vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v143vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v143-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v143-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v143-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v143-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v143-turn1.json" \
    -o "$OUT/v143-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v143-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v143-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v143-turn1.json'))
reply = open(f'{out}/v143-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v143-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v143-turn2.json" \
    -o "$OUT/v143-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v143-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v143val.done"
fi

if want v144val && ! phase_done v144val; then
  log "=== v144val (the twentieth bump: v1.4.4 ede0ee294d — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v144val.md"; : > "$P"
  echo "# v144val (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v144val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v144val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v144val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v144-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v144-req.json" > "$OUT/v144-greedy.json" || true
    SHA=$(content_sha "$OUT/v144-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v144val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v144 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v144hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v144val" --output-dir "$OUT/v144hm" --parallel 2 \
    --json-file "$OUT/v144hm/hm.json" > "$OUT/v144hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v144hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v144vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v144vision/vision.json" > "$OUT/v144vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v144vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v144-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v144-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v144-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v144-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v144-turn1.json" \
    -o "$OUT/v144-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v144-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v144-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v144-turn1.json'))
reply = open(f'{out}/v144-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v144-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v144-turn2.json" \
    -o "$OUT/v144-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v144-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v144val.done"
fi


if want v145val && ! phase_done v145val; then
  log "=== v145val (the twenty-first bump: v1.4.5 c922e1398 — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v145val.md"; : > "$P"
  echo "# v145val (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v145val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v145val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v145val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v145-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v145-req.json" > "$OUT/v145-greedy.json" || true
    SHA=$(content_sha "$OUT/v145-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v145val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v145 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v145hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v145val" --output-dir "$OUT/v145hm" --parallel 2 \
    --json-file "$OUT/v145hm/hm.json" > "$OUT/v145hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v145hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v145vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v145vision/vision.json" > "$OUT/v145vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v145vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v145-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v145-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v145-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v145-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v145-turn1.json" \
    -o "$OUT/v145-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v145-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v145-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v145-turn1.json'))
reply = open(f'{out}/v145-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v145-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v145-turn2.json" \
    -o "$OUT/v145-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v145-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v145val.done"
fi



if want v146val && ! phase_done v146val; then
  log "=== v146val (the twenty-second bump: v1.4.6 f9e247adf — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v146val.md"; : > "$P"
  echo "# v146val (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v146val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v146val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v146val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v146-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v146-req.json" > "$OUT/v146-greedy.json" || true
    SHA=$(content_sha "$OUT/v146-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v146val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v146 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v146hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v146val" --output-dir "$OUT/v146hm" --parallel 2 \
    --json-file "$OUT/v146hm/hm.json" > "$OUT/v146hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v146hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v146vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v146vision/vision.json" > "$OUT/v146vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v146vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v146-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v146-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v146-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v146-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v146-turn1.json" \
    -o "$OUT/v146-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v146-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v146-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v146-turn1.json'))
reply = open(f'{out}/v146-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v146-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v146-turn2.json" \
    -o "$OUT/v146-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v146-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v146val.done"
fi




if want v147val && ! phase_done v147val; then
  log "=== v147val (the twenty-third bump: v1.4.7 beb7f1f4e — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v147val.md"; : > "$P"
  echo "# v147val (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v147val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v147val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v147val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v147-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v147-req.json" > "$OUT/v147-greedy.json" || true
    SHA=$(content_sha "$OUT/v147-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v147val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v147 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v147hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v147val" --output-dir "$OUT/v147hm" --parallel 2 \
    --json-file "$OUT/v147hm/hm.json" > "$OUT/v147hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v147hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v147vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v147vision/vision.json" > "$OUT/v147vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v147vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v147-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v147-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v147-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v147-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v147-turn1.json" \
    -o "$OUT/v147-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v147-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v147-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v147-turn1.json'))
reply = open(f'{out}/v147-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v147-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v147-turn2.json" \
    -o "$OUT/v147-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v147-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v147val.done"
fi





if want v148val && ! phase_done v148val; then
  log "=== v148val (the twenty-fourth bump: v1.4.8 f72ae86d4 — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v148val.md"; : > "$P"
  echo "# v148val (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v148val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v148val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v148val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v148-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v148-req.json" > "$OUT/v148-greedy.json" || true
    SHA=$(content_sha "$OUT/v148-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v148val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v148 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v148hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v148val" --output-dir "$OUT/v148hm" --parallel 2 \
    --json-file "$OUT/v148hm/hm.json" > "$OUT/v148hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v148hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v148vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v148vision/vision.json" > "$OUT/v148vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v148vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v148-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v148-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v148-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v148-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v148-turn1.json" \
    -o "$OUT/v148-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v148-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v148-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v148-turn1.json'))
reply = open(f'{out}/v148-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v148-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v148-turn2.json" \
    -o "$OUT/v148-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v148-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v148val.done"
fi






if want v149val && ! phase_done v149val; then
  log "=== v149val (the twenty-fifth bump: v1.4.9 2e284b6f8 — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v149val.md"; : > "$P"
  echo "# v149val (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v149val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v149val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v149val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v149-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v149-req.json" > "$OUT/v149-greedy.json" || true
    SHA=$(content_sha "$OUT/v149-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v149val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v149 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v149hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v149val" --output-dir "$OUT/v149hm" --parallel 2 \
    --json-file "$OUT/v149hm/hm.json" > "$OUT/v149hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v149hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v149vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v149vision/vision.json" > "$OUT/v149vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v149vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v149-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v149-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v149-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v149-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn1.json" \
    -o "$OUT/v149-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v149-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v149-turn1.json'))
reply = open(f'{out}/v149-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v149-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn2.json" \
    -o "$OUT/v149-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v149val.done"
fi







if want v149perf && ! phase_done v149perf; then
  log "=== v149perf (the v1.4.9 live-engine measurement window:" \
    "the decode anchors + the 4th-window legs + the" \
    "compression-flip state-size read — three fronts, one serve)"
  P="$OUT/34-v149perf.md"; : > "$P"
  echo "# v149perf (v1.4.9 2e284b6f8 + the re-anchored store; the" \
    "measurements: (a) the decode anchors re-ground (the" \
    "steady-state probes vs the order-matched band), (a3) the" \
    "4th-window legs (the g4 shape at depth — the pool's" \
    "enough-for-4 line is the precondition), (a4) the" \
    "compression-flip state-size read (the widened capture's" \
    "kept-state MiB counts vs the pcs6val compression-ON" \
    "receipts); the safety: the witness + the §2 gates)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v149perf.md" >> "$P"
  echo "- the standing-config note: the ADOPTED store size rides" \
    "(PROMPT_CACHE_GIB=6 — the pcs6val adoption, round 207)" >> "$P"
  log "v149perf: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v149perf: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.3 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v149-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v149-req.json" > "$OUT/v149-greedy.json" || true
    SHA=$(content_sha "$OUT/v149-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v149perf: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v149 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v149hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v149perf" --output-dir "$OUT/v149hm" --parallel 2 \
    --json-file "$OUT/v149hm/hm.json" > "$OUT/v149hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v149hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v149vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v149vision/vision.json" > "$OUT/v149vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v149vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v149-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v149-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v149-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v149-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn1.json" \
    -o "$OUT/v149-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v149-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v149-turn1.json'))
reply = open(f'{out}/v149-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v149-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn2.json" \
    -o "$OUT/v149-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v149perf.done"
fi








if want v149store && ! phase_done v149store; then
  log "=== v149store (the compression-flip state-size A/B on the" \
    "v1.4.9 serve: the store-page delta per giant state, ON vs OFF" \
    "— the metrics-scraping instrument)"
  P="$OUT/35-v149store.md"; : > "$P"
  echo "# v149store (the compression-flip state-size A/B: arm A the" \
    "v1.4.9 default OFF, arm B TF_KV_COMPRESS_LOSSLESS=1 — the" \
    "same planted giant conversation on both arms; the value: the" \
    "store-page delta per state read from the METRICS" \
    "(kv_pool_reclaimable_tokens before/after — the v1.4.9 log" \
    "lines are gone; the round-209 lesson: the metrics are the" \
    "instrument now); the safety: the turn-2 value on both arms" \
    "and the arm-env witnesses)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v149store.md" >> "$P"
  echo "- the standing-config note: the ADOPTED store size rides" \
    "(PROMPT_CACHE_GIB=6 — the pcs6val adoption, round 207); the" \
    "image is the LIVE v1.4.9 (the pin matches the marker — the" \
    "pin gate passes without a rebuild)" >> "$P"
  echo "- the ON anchor: the pcs6val receipt's state-1 (249,752 tok" \
    "= 1,738 MiB, compression ON, v1.4.8) = 7.13 KiB/token — the" \
    "arm-B comparison target" >> "$P"
  # ---- the metrics scraper: the store-held pages before/after.
  # The copy-out is ASYNC (the round-211-cont lesson: the window's
  # immediate post-reply samples read 0 on BOTH arms while the state
  # landed a beat later) — sample until two consecutive reads agree,
  # bounded at ~20 s.
  store_pages() {  # the kv_pool_reclaimable gauge, settle-polled.
    # NO own auth header: the campaign's curl wrapper (the round-204
    # form) injects the Bearer header on EVERY curl call — a second
    # -H here produced TWO Authorization headers and the serve read
    # the scrape as unauthenticated (the 401s in the voided window's
    # log; the round-211-cont lesson).
    local P1 P2 I
    P1=""
    for I in $(seq 1 10); do
      P2=$(curl -s -m 5 "http://127.0.0.1:$PORT/metrics" \
        | grep "^tensorfold:kv_pool_reclaimable_tokens" \
        | grep -oE "[0-9]+$" | head -1) || P2=""
      if [ -n "$P1" ] && [ "$P1" == "$P2" ]; then
        echo "$P2"; return 0
      fi
      P1="$P2"
      sleep 2
    done
    echo "${P2:-0}"  # the last sample; never a silent 0 — the
                     # receipt carries WHICH settle state this was
    return 0
  }
  # ---- the value conversation: the hostcacheval builder (the same
  # ~249,752-token state on both arms — the engine's usage
  # .prompt_tokens is the size witness; the phase refuses an arm
  # whose turn-1 prompt is < 200k)
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/vs-turn1.json", "w"))
PYEOF
  }
  hc2_conv
  # ---- the arm runner: $1 = a|b
  vs_arm() {
    local arm="$1" HCENV=() S T1R T2 T2S
    # BOTH arms funded at the ADOPTED 6 GiB; the COMPRESSION is the
    # delta: A the v1.4.9 default (OFF), B the v1.4.8 behavior (=1).
    HCENV=(TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6)
    [ "$arm" = a ] && HCENV+=(TF_KV_COMPRESS_LOSSLESS=0)
    [ "$arm" = b ] && HCENV+=(TF_KV_COMPRESS_LOSSLESS=1)
    echo "## arm $arm (load + the state-size pair)" >> "$P"
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        "${HCENV[@]}"; then
      echo "- load $(( $(date +%s) - S )) s" >> "$P"
      echo "- the serve line: $(serve_line)" >> "$P"
    else
      echo "- REFUSED (the prepare/start log's tail):" >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "v149store: the arm-$arm serve refused"
    fi
    # the arm-distinctness duty: the env must reach rank-0's container
    local E0 WANTV
    # the arm-distinctness duty: rank-0's env carries the arm's value
    # (A the explicit 0, B the explicit 1) — the grep pattern IS the
    # expected value; the count must be exactly 1 (the first staging's
    # inverted witness — want-ZERO matches — died on arm A's own
    # legitimate =0 line; the void, campaign-20261223-133034).
    local E0 WANTV
    WANTV=0; [ "$arm" = b ] && WANTV=1
    E0=$(docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | { grep -c "TF_KV_COMPRESS_LOSSLESS=$WANTV$" || true; })
    [ "$E0" == 1 ] || die \
      "v149store: arm $arm ran WITHOUT the expected compression env" \
      "(rank-0 env saw $E0 matching lines, wanted 1 x" \
      "TF_KV_COMPRESS_LOSSLESS=$WANTV)"
    echo "- the arm-$arm env witness: rank-0 carries" \
      "TF_KV_COMPRESS_LOSSLESS=$WANTV (the arm's value, exactly once)" \
      >> "$P"
    # the metrics BEFORE the fill (the store is empty at boot; the
    # sample is the baseline)
    local PB PA
    PB=$(store_pages) || PB=0
    echo "- the store pages BEFORE the fill (the metrics): $PB" >> "$P"
    # turn 1 (cold): the fill — the model keeps the state
    S=$(date +%s)
    T1R=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" \
      --data @"$OUT/vs-turn1.json") || T1R=""
    local T1W=$(( $(date +%s) - S ))
    local TOK R
    R=$(printf '%s' "$T1R" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    print(d['usage']['prompt_tokens'],
          d['choices'][0]['message'].get('content') or '')
except Exception:
    print('0 ')") 2>/dev/null
    TOK=${R%% *}
    [ "$TOK" -ge 200000 ] || die \
      "v149store: arm $arm's turn-1 prompt is $TOK tokens (< 200k" \
      " — the size witness failed)"
    echo "- turn 1 (cold): ${T1W}s; the engine's own prompt_tokens:" \
      "$TOK; reply: $(printf '%s' "$R" | cut -d' ' -f2- | head -c 12)" \
      >> "$P"
    # the metrics AFTER the fill: the store now holds the state
    PA=$(store_pages) || PA=0
    # the cross-check gauge: the kept-tokens counter must show the
    # state too (the two gauges disagreeing is a finding, not silence)
    local CT
    CT=$(curl -s -m 5 "http://127.0.0.1:$PORT/metrics" \
      | grep "^tensorfold:prompt_tokens_cached_total" \
      | grep -oE "[0-9]+$" | head -1) || CT=0
    # the kept-tokens counter updates with the SAME async copy-out —
    # one immediate sample read 0 in window 4 while the pool gauge
    # (settle-polled) carried the state; a later live check shows the
    # counter live. The cross-gauge is secondary; the primary number
    # is the settle-polled pool gauge.
    echo "- the store pages AFTER the fill (the metrics): $PA; the" \
      "kept-tokens gauge: $CT" >> "$P"
    echo "- THE STATE-SIZE NUMBER: $((PA - PB)) pool tokens held by" \
      "ONE giant state ($TOK tokens) — arm $arm" >> "$P"
    [ "$PA" -gt 0 ] || echo "- WARNING: the store-page sample read 0" \
      "after the fill — the copy-out may still be in flight (the" \
      "settle loop exhausted); the state-size number for this arm is" \
      "NOT measured" >> "$P"
    # turn 2: the resume value rides both arms
    HC_REPLY=$(printf '%s' "$R" | cut -d' ' -f2-) \
      python3 - "$OUT/vs-turn2.json" "$OUT" <<'PYEOF'
import json, os, sys
t1 = json.load(open(f"{sys.argv[2]}/vs-turn1.json"))
msgs = list(t1["messages"])
msgs.append({"role": "assistant", "content": os.environ["HC_REPLY"]})
msgs.append({"role": "user", "content": "What warehouse did the "
             "manifest above carry? Reply with just the ID."})
json.dump({"model": t1["model"], "temperature": t1["temperature"],
           "max_tokens": t1["max_tokens"], "messages": msgs},
          open(sys.argv[1], "w"))
PYEOF
    T2S=$(date +%s)
    curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" \
      --data @"$OUT/vs-turn2.json" > "$OUT/vs-$arm-t2.json" || true
    T2=$(( $(date +%s) - T2S ))
    echo "$T2" > "$OUT/vs-$arm-t2.wall"
    echo "- turn 2: ${T2}s <- THE VALUE NUMBER (arm $arm)" >> "$P"
  }
  # ---- arm A: the v1.4.9 default (compression OFF)
  vs_arm a
  # ---- arm B: the v1.4.8 behavior (compression ON)
  vs_arm b
  # ---- the verdict
  echo "## the verdict" >> "$P"
  python3 -c "
try:
    a = open('$OUT/vs-a-t2.wall').read().strip()
    b = open('$OUT/vs-b-t2.wall').read().strip()
    print('- arm A (OFF) turn-2: %s s; arm B (ON): %s s' % (a, b))
except Exception as e:
    print('- the value parse failed:', e)" >> "$P" || true
  echo "- the state-size verdict: the receipt's TWO 'THE STATE-SIZE" \
    "NUMBER' lines (arm A OFF vs arm B ON) ARE the compression" \
    "effect on the store; the pcs6val ON anchor is 7.13 KiB/token" \
    "(249,752 tok = 1,738 MiB). The 6 GiB funding holds N giant" \
    "states = 6 GiB ÷ the measured per-state cost — the ADOPTION" \
    "re-derives from THIS receipt, not the pcs6val one." >> "$P"
  touch "$OUT/.v149store.done"
fi

if want giant4val && ! phase_done giant4val; then
  log "=== giant4val (the four-giant-window legs + the decode" \
    "re-ground on the live v1.4.9 engine — two fronts, one serve)"
  P="$OUT/36-giant4val.md"; : > "$P"
  echo "# giant4val (the four-giant-window value read: FOUR" \
    "~250K-token states planted SEQUENTIALLY (the round-197 policy:" \
    "never concurrent long prefills), then the four turn-2s fired" \
    "CONCURRENTLY (resumes+decode — no prefill storm); the" \
    "content-safety: four DISTINCT manifest ids, each reply carries" \
    "its OWN id and none of the others; the decode re-ground: the" \
    "steady-state solo probe vs the v1.4.8 cardbattery's d0 c1 tg" \
    "54.9 (the ±5% order-matched band re-dates the anchors);" \
    "the pool accounting: the settle-polled kv_pool_reclaimable" \
    "gauge (the round-211 instrument; the wrapper carries the" \
    "auth))" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_giant4val.md" >> "$P"
  echo "- the standing-config note: the ADOPTED store size rides" \
    "(PROMPT_CACHE_GIB=6); the compression rides the v1.4.9 default" \
    "(the v149store receipt: the flip is free)" >> "$P"
  echo "- the state-size constant: 247,808 pool tokens per ~250K" \
    "state (the v149store receipt); four states ≈ 1,936 pages of" \
    "the 4,100-page pool" >> "$P"
  # ---- THE SERVE BOOTSTRAP (the void fix: the window's first
  # run measured against NO serve — the phase never called
  # restart; the curls died on the stopped port and the guards
  # swallowed every zero, campaign-20261223-150125). ONE serve
  # for the whole phase: the four windows share it (the
  # fewer-bigger-windows rule); the v149store restart form,
  # the adopted config, the compression at the v1.4.9 default.
  S4=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6; then
    echo "- load $(( $(date +%s) - S4 )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "giant4val: the serve refused"
  fi
  # ---- the metrics scraper: the settle-polled form (the round-211
  # instrument; NO own auth header — the wrapper carries it)
  store_pages() {
    P1=""
    for I in $(seq 1 10); do
      P2=$(curl -s -m 5 "http://127.0.0.1:$PORT/metrics" \
        | grep "^tensorfold:kv_pool_reclaimable_tokens" \
        | grep -oE "[0-9]+$" | head -1) || P2=""
      if [ -n "$P1" ] && [ "$P1" == "$P2" ]; then
        echo "$P2"; return 0
      fi
      P1="$P2"
      sleep 2
    done
    echo "${P2:-0}"
    return 0
  }
  # ---- the four conversations: ONE builder, four distinct ids
  g4_conv() {  # $1 = the id noun, $2 = the id number, $3 = the out file
    G4NOUN="$1" G4NUM="$2" python3 - "$3" "$OUT" <<'PYEOF'
import json, os, sys
noun, num = os.environ["G4NOUN"], os.environ["G4NUM"]
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    f" Somewhere above, a manifest reads {noun}-{num}. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + f"\n\nReply with just the {noun.lower()} "
                    "ID from the manifest above."}]}
json.dump(t1, open(out, "w"))
PYEOF
  }
  g4_conv FOUNDARY 74213 "$OUT/g4-w1-turn1.json"
  g4_conv GRANARY 31899 "$OUT/g4-w2-turn1.json"
  g4_conv BEACON 55201 "$OUT/g4-w3-turn1.json"
  g4_conv AQUEDUCT 80864 "$OUT/g4-w4-turn1.json"
  # ---- the planter: ONE giant state per call, SEQUENTIAL (the
  # round-197 policy); each turn-1 reply carries its own id
  g4_plant() {  # $1 = the window number 1..4
    local w="$1" S R
    S=$(date +%s)
    R=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" \
      --data @"$OUT/g4-w$w-turn1.json") || R=""
    local W=$(( $(date +%s) - S ))
    printf '%s' "$R" > "$OUT/g4-w$w-t1resp.json"
    python3 -c "
import json, sys
try:
    d = json.load(open('$OUT/g4-w$w-t1resp.json'))
    print(d['usage']['prompt_tokens'],
          d['choices'][0]['message'].get('content') or '')
except Exception:
    print('0 ')" > "$OUT/g4-w$w-t1.txt" 2>/dev/null || true
    echo "- window $w turn 1 (the sequential prefill): ${W}s;" \
      "prompt_tokens $(cut -d' ' -f1 "$OUT/g4-w$w-t1.txt");" \
      "reply: $(cut -d' ' -f2- "$OUT/g4-w$w-t1.txt" | head -c 16)" \
      >> "$P"
    local GOT
    GOT=$(cut -d' ' -f1 "$OUT/g4-w$w-t1.txt")
    [ "$GOT" -ge 200000 ] 2>/dev/null || die \
      "giant4val: window $w's turn-1 prompt is $GOT tokens" \
      "(< 200k — the fill witness failed; the serve may be" \
      "down: an empty reply is a DIE, never a zero printed" \
      "and carried past — the void's silent-zero class)"
  }
  # ---- the pool accounting after each plant (the keep-vs-evict
  # ladder: the store-pages climb until the budget bites)
  PB4=$(store_pages) || PB4=0
  echo "- the store pages BEFORE any plant (the metrics): $PB4" \
    >> "$P"
  g4_plant 1
  P1=$(store_pages) || P1=0
  echo "- the store pages after window 1: $P1" >> "$P"
  g4_plant 2
  P2=$(store_pages) || P2=0
  echo "- the store pages after window 2: $P2" >> "$P"
  g4_plant 3
  P3=$(store_pages) || P3=0
  echo "- the store pages after window 3: $P3" >> "$P"
  g4_plant 4
  P4=$(store_pages) || P4=0
  echo "- the store pages after window 4: $P4" >> "$P"
  echo "- THE POOL LADDER: $PB4 -> $P1 -> $P2 -> $P3 -> $P4 (the" \
    "four-state residency; a flat step means an eviction — the" \
    "keep-vs-evict finding)" >> "$P"
  # ---- the concurrent legs: four turn-2s at once (resumes+decode —
  # NO prefill storm; the round-197 policy holds by construction)
  echo "## the concurrent legs (four turn-2 resumes at once; the" \
    "content-safety: each reply carries its OWN id and none of the" \
    "other three)" >> "$P"
  for w in 1 2 3 4; do
    case $w in
      1) NOUN=FOUNDARY; NUM=74213;;
      2) NOUN=GRANARY;  NUM=31899;;
      3) NOUN=BEACON;   NUM=55201;;
      4) NOUN=AQUEDUCT; NUM=80864;;
    esac
    G4W="$w" G4NOUN="$NOUN" G4NUM="$NUM" python3 - "$OUT" <<'PYEOF'
import json, os, sys
w = os.environ["G4W"]; noun = os.environ["G4NOUN"]
out = sys.argv[1]
t1 = json.load(open(f"{out}/g4-w{w}-turn1.json"))
try:
    reply = json.load(
        open(f"{out}/g4-w{w}-t1resp.json"))["choices"][0]\
        ["message"].get("content") or ""
except Exception:
    reply = ""
msgs = list(t1["messages"])
msgs.append({"role": "assistant", "content": reply})
msgs.append({"role": "user", "content": f"What {noun.lower()} did "
             "the manifest above carry? Reply with just the ID."})
json.dump({"model": t1["model"], "temperature": t1["temperature"],
           "max_tokens": t1["max_tokens"], "messages": msgs},
          open(f"{out}/g4-w{w}-turn2.json", "w"))
PYEOF
  done
  S=$(date +%s)
  for w in 1 2 3 4; do
    curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" \
      --data @"$OUT/g4-w$w-turn2.json" > "$OUT/g4-w$w-t2resp.json" &
  done
  wait
  T2W=$(( $(date +%s) - S ))
  echo "- the four concurrent turn-2s completed in ${T2W}s total" \
    >> "$P"
  # ---- the content safety: each reply its OWN id, none of the others
  python3 - "$OUT" <<'PYEOF' >> "$P" 2>&1 || true
import json, sys
out = sys.argv[1]
windows = [("1", "FOUNDARY", "74213"), ("2", "GRANARY", "31899"),
           ("3", "BEACON", "55201"), ("4", "AQUEDUCT", "80864")]
ok = 0
for w, noun, num in windows:
    try:
        d = json.load(open(f"{out}/g4-w{w}-t2resp.json"))
        c = d["choices"][0]["message"].get("content") or ""
        mine = num in c
        others = any(num2 in c for w2, noun2, num2
                     in windows if w2 != w)
        mark = "PASS" if (mine and not others) else "FAIL"
        if mine and not others: ok += 1
        print(f"- window {w} ({noun}-{num}): carries own={mine},"
              f" carries-others={others} -> {mark}")
    except Exception as e:
        print(f"- window {w}: the parse failed: {e}")
print(f"- THE CONTENT-SAFETY VERDICT: {ok}/4 clean — the four-giant-"
      "window shape holds content-safe only at 4/4")
PYEOF
  PA2=$(store_pages) || PA2=0
  echo "- the store pages AFTER the concurrent legs: $PA2" >> "$P"
  # ---- the decode re-ground: the steady-state solo probe
  echo "## the decode re-ground (the steady-state solo probe; the" \
    "comparison: the v1.4.8 cardbattery's d0 c1 tg 54.9; the ±5%" \
    "band re-dates the anchors)" >> "$P"
  MODEL=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c "
import json, sys
try: print(json.load(sys.stdin)['data'][0]['id'])
except Exception: print('')" 2>/dev/null) || MODEL=""
  REQ="$OUT/g4-decode-req.json" python3 - "$OUT" <<'PYEOF'
import json, os
req = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
       "messages": [{"role": "user", "content":
                     "List the first eight prime numbers in order, "
                     "comma separated, then state the sum."}]}
req["model"] = os.environ.get("G4MODEL", req["model"])
json.dump(req, open(os.environ["REQ"], "w"))
PYEOF
  # a fresh tiny prompt (NOT a resume): the decode rate is the
  # generation rate on the standing serve
  S=$(date +%s)
  DEC=$(curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H "Content-Type: application/json" \
    --data @"$OUT/g4-decode-req.json") || DEC=""
  DW=$(( $(date +%s) - S ))
  python3 -c "
import json, sys
try:
    d = json.load(open('$OUT/g4-decode-t1.json'))
except Exception:
    d = {}
" 2>/dev/null || true
  DS=$(printf '%s' "$DEC" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    u = d['usage']
    ct = u.get('completion_tokens') or 0
    print(ct)
except Exception:
    print(0)" 2>/dev/null)
  [ "${DS:-0}" -ge 100 ] 2>/dev/null || die \
    "giant4val: the decode probe returned $DS completion tokens" \
    "(< 100 — the rate is not measurable; an empty reply is a" \
    "DIE, never a 0 tok/s printed into the receipt)"
  TPS=$(python3 -c "
ct = int('${DS:-0}')
w = ${DW:-1}
print(round(ct / w, 1) if w else 0)" 2>/dev/null) || TPS=0
  echo "- the decode probe: $DS completion tokens in ${DW}s wall =" \
    "**${TPS:-0} tok/s** (the wall-clock form; the cardbattery's" \
    "54.9 is the engine-reported tok/s — the receipt carries both," \
    "the comparison is the ORDER-MATCHED wall form)" >> "$P"
  echo "- the decode verdict: the anchors re-date ONLY if this" \
    "probe moves beyond the ±5% order-matched band vs the v1.4.8" \
    "cardbattery's decode cells; the L2-hints item's effect lands" \
    "as data either way" >> "$P"
  touch "$OUT/.giant4val.done"
fi

if want v150val && ! phase_done v150val; then
  log "=== v150val (the twenty-sixth bump: v1.4.10 32e087d2 — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v150val.md"; : > "$P"
  echo "# v150val (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v150val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v150val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v150val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.10 engine + the carried" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v149-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v149-req.json" > "$OUT/v149-greedy.json" || true
    SHA=$(content_sha "$OUT/v149-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v150val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v149 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v149hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v150val" --output-dir "$OUT/v149hm" --parallel 2 \
    --json-file "$OUT/v149hm/hm.json" > "$OUT/v149hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v149hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v149vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v149vision/vision.json" > "$OUT/v149vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v149vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v149-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v149-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v149-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v149-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn1.json" \
    -o "$OUT/v149-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v149-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v149-turn1.json'))
reply = open(f'{out}/v149-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v149-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn2.json" \
    -o "$OUT/v149-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v150val.done"
fi

if want knobs2 && ! phase_done knobs2; then
  log "=== knobs2 (the five Tier-A decode/prefill levers from the"
  log "round-215 option scan: GRAPHS, PREFILL_OVERLAP, MOE_DIRECT,"
  log "DSA_COLUMNS, HOST_WFE — the standing battery's own A/B)"
  P="$OUT/38-knobs2.md"; : > "$P"
  echo "# knobs2 (the five env levers, each a timed-restart + the" \
    "bench matrix; the BASE cell first — the current adopted config" \
    "on the clock-capped hosts is the new ground)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_knobs2.md" >> "$P"
  echo "- the scan: docs/ECOSYSTEM.md's round-215 section (the" \
    "desk-verified flag inventory; every flag consumed in real" \
    "engine paths, every default OFF in our engine)" >> "$P"
  echo "- the platform change IN this window: the GPU clock cap" \
    "(2200 MHz, the gb10-clock-cap.service on BOTH hosts) + the apt" \
    "timers masked — the Tier C hygiene landed before this window;" \
    "the BASE cell re-grounds the anchors on the capped clocks" \
    "(the anchors may legitimately move; the receipt reads it)" \
    >> "$P"
  # the A/B cell runner: the knobs phase's knob_cell form — the timed
  # restart + the bench matrix; plus the greedy witness sha per arm.
  # The witness gate is per the docs' OWN wording (the tag's
  # environment.md): overlap/moe-direct claim "the same bytes" and
  # base is the witness ground — those MUST hold 80cc3802 or die.
  # graphs (kernel replay) and dsa-columns (weight re-sharding) do
  # NOT claim bit-equality — their quality gate is the battery cells
  # + hardmode in the receipt, stated here so the receipt reads it.
  k2_cell() {  # $1 label, $2.. env pairs
    local label="$1" S E loaded
    shift
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 "$@"; then
      E=$(date +%s)
      loaded=$(docker logs "$CONTAINER_NAME" 2>&1 \
        | { grep -oE "loaded in [0-9.]+s" || true; } | tail -1)
      echo "## $label — wall $((E-S)) s, engine" \
        "${loaded:-\"(no loaded-in line)\"}" >> "$P"
      echo "- server: $(serve_line)" >> "$P"
      echo "- $(roce_state)" >> "$P"
      # the witness: the greedy content sha must hold (the bit-safety
      # leg) — the boot smoke prints via start.sh into the CAMPAIGN
      # log ($LOG), never the container log (the round-216 void: the
      # docker-logs grep sampled nothing and the bit-equal gate died
      # the base arm on an empty sample — the gate worked, the
      # source lied). tail -1 = this cell's restart (the log
      # accumulates across cells).
      local W
      W=$(grep -oE "witness sha holds \([0-9a-f]{8}" "$LOG" | tail -1)
      echo "- the boot witness: ${W:-NOT SAMPLED}" >> "$P"
      case "$label" in
        base|overlap|moe-direct|host-wfe)
          # the bit-equal-claimed levers + the base: the witness must
          # read IDENTICAL's sha or the arm is void
          echo "$W" | grep -q "80cc3802" || die \
            "knobs2: arm $label's boot witness broke the bit-safety" \
            "leg ($W — the greedy sha must hold on the bit-equal" \
            "claims)"
          ;;
      esac
      bench_perf "knobs2-$label" "$OUT/knobs2-$label" 4 >> "$P"
    else
      echo "## $label — REFUSED (the prepare/start log's tail):" >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "knobs2: the $label cell's serve refused"
    fi
  }
  # ---- the arms: BASE first (the re-ground on the capped clocks),
  # then the five levers, each ON TOP of the adopted config
  # the BASE cell: the adopted config alone (the clock-capped ground)
  k2_cell base
  k2_cell graphs TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0
  k2_cell overlap TF_GLM_PREFILL_OVERLAP=1
  k2_cell moe-direct TF_GLM_MOE_DIRECT=1
  k2_cell dsa-columns TF_GLM_DSA_COLUMNS=1
  k2_cell host-wfe TF_CUDA_HOST_WFE=1
  touch "$OUT/.knobs2.done"
fi

if want graphsqual && ! phase_done graphsqual; then
  log "=== graphsqual (the GRAPHS adoption candidate: TF_GLM_GRAPHS=1 — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-graphsqual.md"; : > "$P"
  echo "# graphsqual (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_graphsqual.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "graphsqual: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "graphsqual: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.10 engine + the carried" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v149-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v149-req.json" > "$OUT/v149-greedy.json" || true
    SHA=$(content_sha "$OUT/v149-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "graphsqual: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v149 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1 \
    TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v149hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "graphsqual" --output-dir "$OUT/v149hm" --parallel 2 \
    --json-file "$OUT/v149hm/hm.json" > "$OUT/v149hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v149hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v149vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v149vision/vision.json" > "$OUT/v149vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v149vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v149-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v149-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v149-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v149-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn1.json" \
    -o "$OUT/v149-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v149-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v149-turn1.json'))
reply = open(f'{out}/v149-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v149-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn2.json" \
    -o "$OUT/v149-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.graphsqual.done"
fi

if want v151val && ! phase_done v151val; then
  log "=== v151val (the twenty-seventh bump: v1.5.0 63932098 — the" \
    "request-start snapshots + TF_GLM_KEPT_SLOT land; the" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-v151val.md"; : > "$P"
  echo "# v151val (the v1.5.0 engine 63932098 + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_v151val.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "v151val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v151val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.10 engine + the carried" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v149-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v149-req.json" > "$OUT/v149-greedy.json" || true
    SHA=$(content_sha "$OUT/v149-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v151val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v149 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1 \
    TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v149hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v151val" --output-dir "$OUT/v149hm" --parallel 2 \
    --json-file "$OUT/v149hm/hm.json" > "$OUT/v149hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v149hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v149vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v149vision/vision.json" > "$OUT/v149vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v149vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v149-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v149-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v149-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v149-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn1.json" \
    -o "$OUT/v149-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v149-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v149-turn1.json'))
reply = open(f'{out}/v149-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v149-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn2.json" \
    -o "$OUT/v149-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.v151val.done"
fi

if want packval && ! phase_done packval; then
  log "=== packval (the B4 checkpoint arm: Mia-AiLab" \
    "GLM-5.3-Flash-EXL3-4bpw-TensorFold (mcg) vs our standing" \
    "TR3 pack — the fidelity claims measured on OUR engine" \
    "re-anchored store rides; the hostcache value re-check)"
  P="$OUT/33-packval.md"; : > "$P"
  echo "# packval (v1.4.4 ede0ee294d + the re-anchored store; the" \
    "value: the hostcache giant-resume carries over; the safety:" \
    "the witness + hardmode + the needle grid)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_packval.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "packval: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "packval: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.10 engine + the carried" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold" \
      DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v149-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v149-req.json" > "$OUT/v149-greedy.json" || true
    SHA=$(content_sha "$OUT/v149-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "packval: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v149 MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold" \
    DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1 \
    TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v149hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "packval" --output-dir "$OUT/v149hm" --parallel 2 \
    --json-file "$OUT/v149hm/hm.json" > "$OUT/v149hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v149hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v149vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v149vision/vision.json" > "$OUT/v149vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v149vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v149-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v149-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v149-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v149-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn1.json" \
    -o "$OUT/v149-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v149-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v149-turn1.json'))
reply = open(f'{out}/v149-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v149-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn2.json" \
    -o "$OUT/v149-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.packval.done"
fi

if want chunk4096 && ! phase_done chunk4096; then
  log "=== chunk4096 (the chunk-doubling lever: the store+025 arm vs"
  log "the standing store — the prefillprof clean anatomy + the"
  log "prefill walls; the Mia-1104 +7% receipt's own shape)"
  P="$OUT/43-chunk4096.md"; : > "$P"
  echo "# chunk4096 (the A/B: arm A the standing store (2048 rows)," \
    "arm B the store+025 (4096 rows); the instruments: the" \
    "prompt-trace stage anatomy per arm + the d0/d4096/d12288" \
    "walls (d12288 = 6 chunks vs 3 — the lever's cell; d4096" \
    "ties as the null-cell check); the pool line reads honestly)" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_chunk4096.md" >> "$P"
  echo "- the anatomy: the round-218 cont receipt (the main-stream" \
    "ffn group 41%, the exchange group 13%, the glue 4.3% — the" \
    "per-chunk costs the doubling amortizes)" >> "$P"
  c4_arm() {  # $1 label a|b, $2 the PATCHES member list (one K=V pair;
              # commas separate members — prepare.sh splits on both)
    local arm="$1" S
    echo "## arm $arm — the store: $2" >> "$P"
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
        TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 \
        TF_GLM_PROF=1 \
        "PATCHES=$2"; then
      echo "- load $(( $(date +%s) - S )) s" >> "$P"
      echo "- the serve line: $(serve_line)" >> "$P"
      echo "- $(roce_state)" >> "$P"
      # the chunk rows from the engine's own boot line (the arm's
      # distinguishing-input witness: A says 2048, B says 4096)
      local ROWS
      ROWS=$(docker logs "$CONTAINER_NAME" 2>&1 \
        | grep -oE "passes of up to [0-9]+ rows" | tail -1)
      echo "- the chunk rows (the arm witness): $ROWS" >> "$P"
      case "$arm" in
        a) echo "$ROWS" | grep -q "2048" || die \
             "chunk4096: arm A's serve reports '$ROWS' — the" \
             "distinguishing input failed (the store carried no" \
             "2048-row ground)" ;;
        b) echo "$ROWS" | grep -q "4096" || die \
             "chunk4096: arm B's serve reports '$ROWS' — the" \
             "025 member did not reach the binary (the PATCHES env" \
             "did not re-prepare; the round-204 lesson)" ;;
      esac
      # the pool line: the memory cost reads honestly per arm
      local POOL
      POOL=$(docker logs "$CONTAINER_NAME" 2>&1 \
        | grep -oE "taking [0-9]+ pages[^;]*" | tail -1)
      echo "- the pool: $POOL" >> "$P"
      local CAP
      CAP=$(docker logs "$CONTAINER_NAME" 2>&1 \
        | grep -oE "enough for [0-9]+ at a [0-9]+-token" | tail -1)
      echo "- the capacity: $CAP" >> "$P"
      echo "$CAP" | grep -q "enough for 4" || die \
        "chunk4096: arm $arm's serve reports '$CAP' — the chunk" \
        "doubled the scratch past the room for 4 windows (the value" \
        "gate; the arm dies here, not at qualification)"
      # the prefill walls: the d0 + d4096 single-shot prefill probes
      # (the fill time IS the value number; the resume value rides
      # the gate battery separately if the arm qualifies)
      local D0 D4K D12K
      D0=$(c4probe 0)
      D4K=$(c4probe 4096)
      D12K=$(c4probe 12288)
      echo "- the walls: d0 ${D0}; d4096 ${D4K}; d12288 ${D12K}" >> "$P"
      echo "- THE PREFILL NUMBER (arm $arm): d12288 ${D12K}" >> "$P"
      echo "- the null-cell check: d4096 must tie across arms (one" \
        "chunk of ~2035 tokens either way; a gap means something" \
        "else moved)" >> "$P"
      # the clean per-arm anatomy: the prompt-trace stage rows the
      # serve logs by itself (the round-218 cont instrument)
      docker logs "$CONTAINER_NAME" 2>&1 | grep "glm prompt stage" \
        | grep "rank=0" >> "$OUT/43-anatomy-$arm.log" || true
      local WF
      WF=$(grep "stage=wait_filled" "$OUT/43-anatomy-$arm.log" \
        | grep -oE "ms=[0-9.]+" | cut -d= -f2 \
        | awk '{s+=$1} END {printf "%.0f", s}' || true)
      WF=${WF:-0}
      echo "- the wait_filled sum (rank 0): ${WF:-0} ms" >> "$P"
    else
      echo "- REFUSED (the prepare/start log's tail):" >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "chunk4096: the arm-$arm serve refused"
    fi
  }
  # the probe: one fresh prefill of N tokens, timed
  c4probe() {  # $1 depth tokens (0 or 4096): one timed prefill+draw;
               # prints "<wall>s (<n> prompt tokens)" — rides chat() so
               # the auth wrapper applies (the round-218 lesson)
    local d="$1"
    local req="$OUT/c4-$d-req.json" t0 el resp pt
    if [[ ! -f "$req" ]]; then
      python3 - "$req" "$FILL_WORDS" "$d" <<'CEOF'
import json, random, sys
req, words = sys.argv[1], sys.argv[2].split()
depth = int(sys.argv[3])
random.seed(77 + depth)
# words = depth//2: tokens ~= 2 a word, so d12288 fills ~12.3K tokens =
# 6 chunks on arm A (2048) vs 3 on arm B (4096) — the cell the A/B sees
n = max(depth // 2, 1)
body = " ".join(words[i % len(words)] +
                (f"-{i % 89}" if i % 13 == 0 else "")
                for i in range(n))
q = ("Write a 300-word technical summary of a harbor crane's"
     " maintenance cycle. Do not use any formatting.")
prompt = q if depth == 0 else body + "\n\n" + q
json.dump({"model": "GLM-5.3-Flash-EXL3",
           "messages": [{"role": "user", "content": prompt}],
           "temperature": 0, "max_tokens": 256}, open(req, "w"))
CEOF
    fi
    t0=$(date +%s.%N)
    resp=$(chat "$req" 900)
    [[ $? -eq 0 ]] || die "chunk4096: the d$d probe failed"
    el=$(python3 -c "print(f'{$(date +%s.%N)-$t0:.1f}')")
    pt=$(printf '%s' "$resp" | python3 -c \
      "import json,sys; print(json.load(sys.stdin)['usage']['prompt_tokens'])")
    printf '%ss (%s prompt tokens)' "$el" "$pt"
  }
  # ---- arm A: the standing store's 9-member list, passed
  # EXPLICITLY (never an ambient default — the round-204 lesson)
  # the in-quote continuation form: a backslash-newline INSIDE the
  # double quotes continues the string (the out-of-quote form made
  # bash execute the second quoted word as a command — the rc=127
  # void, the round-204 quoted-continuation class again)
  A_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch"
  c4_arm a "$A_PATCHES"
  # ---- arm B: the store + 025 via PATCHES (config.sh's real
  # arm-arming env: fingerprinted, so the restart re-prepares and
  # the image rebuild carries the member; one K=V pair)
  C4_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,025-chunk4096.patch"
  c4_arm b "$C4_PATCHES"
  touch "$OUT/.chunk4096.done"
fi

if want mul1val && ! phase_done mul1val; then
  log "=== mul1val (the B1 checkpoint arm UNBLOCKED: the 027" \
    "admission member + the Mia-AiLab v2-4bpw mul1 pack vs our" \
    "standing TR3 pack — the fork ~2x prefill claim measured" \
    "on OUR engine; the load refusal itself is a receipt)"
  P="$OUT/46-mul1val.md"; : > "$P"
  echo "# mul1val (the 027 member: the admit() mul1 lift; the" \
    "value: the ~2x prefill claim measured; the safety: the" \
    "witness recorded per arm (a checkpoint change moves it) +" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_packval.md" >> "$P"
  echo "- the carry-forward set: TF_GLM_KEPT_SLOT default-on (a" \
    "finished stream's state stays in its slot — our multi-turn" \
    "territory), the request-start snapshots (#5377: the refs" \
    "module + Pool.moveResident), the copy-policy sampled-request" \
    "refusal, the tensorfold verify CLI; TF_GLM_DSA_COLUMNS stays" \
    "OFF (knobs-qual candidate)" >> "$P"
  log "mul1val: explicit prepare (the fingerprint moved: TF_COMMIT" \
    "+ the patch bodies + the 027 member)"
  # the prepare MUST carry the member list too — the bare prepare
  # builds config.sh's default image and the restart's PATCHES env
  # then cannot add 027 to an already-built image (the void this fix
  # closes: the engine refused the mul1 codebook by name because the
  # binary never carried the admission lift)
  MUL1_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,\
031-name-the-tensor.patch,032-name-the-shape.patch,\
033-dense-width.patch,034-draft-set-mul1.patch"
  if ! PATCHES="$MUL1_PATCHES" scripts/prepare.sh </dev/null >>"$LOG" \
      2>&1; then die \
    "mul1val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.10 engine + the carried" \
    "store)" >> "$P"
  S=$(date +%s)
  CD_PAIRS=()
  if [[ "${MUL1_CD:-0}" == 1 ]]; then
    CD_PAIRS+=(CUDA_ENABLE_COREDUMP_ON_EXCEPTION=1 \
      CUDA_COREDUMP_FILE=/tmp/tf-cd-%p)
  fi
  # MUL1_NVLS=0: NCCL's symmetric-memory GIN path off — the Xid-31
  # reduce_scatter_gin fault discriminates against the GIN window
  # reservation interacting with the mul1 pack's VMM map.
  if [[ "${MUL1_NVLS:-1}" == 0 ]]; then
    CD_PAIRS+=(NCCL_NVLS_ENABLE=0)
  fi
  # MUL1_GIN=0: NCCL's GIN (GPU-initiated networking) path off — the
  # direct switch for the reduce_scatter_gin fault (NVLS off did not
  # stop it; GIN has its own enable).
  if [[ "${MUL1_GIN:-1}" == 0 ]]; then
    CD_PAIRS+=(NCCL_GIN_ENABLE=0)
  fi
  if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
      DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=${MUL1_GRAPHS:-1} TF_GLM_INDEX_SHARE=0 \
      "${CD_PAIRS[@]}" \
      "PATCHES=$MUL1_PATCHES"; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/mul1val-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/mul1val-req.json" > "$OUT/mul1val-greedy.json" || true
    SHA=$(content_sha "$OUT/mul1val-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "mul1val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates mul1val MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
    DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    PROMPT_CACHE_GIB=6 TF_GLM_HOST_CACHE=1 \
    TF_GLM_GRAPHS=${MUL1_GRAPHS:-1} TF_GLM_INDEX_SHARE=0 \
    "PATCHES=$MUL1_PATCHES" \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v149hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "packval" --output-dir "$OUT/v149hm" --parallel 2 \
    --json-file "$OUT/v149hm/hm.json" > "$OUT/v149hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v149hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v149vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v149vision/vision.json" > "$OUT/v149vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v149vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the hostcache value re-check (the funded serve: the" \
    "~250k planted conversation, turn-2 TTFT far below the" \
    "re-prefill; the engine lines kept/resumed/refused)" >> "$P"
  hc2_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                for i, w in ((i, words[i % len(words)])
                             for i in range(n)))
mid = len(fill) // 2
fill = fill[:mid] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[mid:]
t1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
      "messages": [{"role": "user", "content":
                    fill + "\n\nReply with just the warehouse "
                    "ID from the manifest above."}]}
json.dump(t1, open(f"{out}/v149-turn1.json", "w"))
print("built:", os.path.getsize(f"{out}/v149-turn1.json"),
      "bytes")
PYEOF
  }
  hc2_conv
  python3 -c "import json,sys
d = json.load(open('$OUT/v149-turn1.json'))
d['model'] = '$SERVED_NAME'
json.dump(d, open('$OUT/v149-turn1.json', 'w'))"
  S=$(date +%s)
  curl -s -m 600 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn1.json" \
    -o "$OUT/v149-t1-out.json" || true
  echo "- turn 1 (cold): $(( $(date +%s) - S )) s" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t1-out.json'))
    print('- turn 1 the engine own prompt_tokens:',
          d['usage']['prompt_tokens'])
    c = d['choices'][0]['message'].get('content') or ''
    open('$OUT/v149-t1-reply.txt', 'w').write(c)
    print('- turn 1 reply:', repr(c[:20]))
except Exception as e:
    print('- the turn-1 parse failed:', e)" >> "$P"
  python3 - "$OUT" <<'PYEOF'
import json, sys
out = sys.argv[1]
d1 = json.load(open(f'{out}/v149-turn1.json'))
reply = open(f'{out}/v149-t1-reply.txt').read()
t2 = {"model": d1["model"], "temperature": 0,
      "max_tokens": 2048,
      "messages": [d1["messages"][0],
                   {"role": "assistant", "content": reply},
                   {"role": "user",
                    "content": "Now say the warehouse ID "
                               "again, digits only."}]}
json.dump(t2, open(f'{out}/v149-turn2.json', 'w'))
PYEOF
  S=$(date +%s)
  curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data @"$OUT/v149-turn2.json" \
    -o "$OUT/v149-t2-out.json" || true
  T2=$(( $(date +%s) - S ))
  echo "- turn 2: ${T2}s <- THE VALUE NUMBER" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v149-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:20]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
  # the value-pair's FULL state-size witness (the round-209 lesson: the
  # tail -4 slice lost the kept/resumed state lines to the g-gates'
  # earlier probes; the wider slice carries every line since the value
  # pair began — the compression-flip state-size read depends on these
  # lines being IN the receipt).
  echo "- the state-size witness (every prompt-cache line since the" \
    "value pair started — the kept-state MiB counts are the" \
    "compression-flip read's data):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE 'prompt cache|kept nothing|resumed' \
    | tail -16 | sed 's/^/  /' >> "$P" || true
  echo "- the verdict bar: turn 2 under ~30 s (vs the ~160 s" \
    "re-prefill), the context kept, the engine lines showing" \
    "kept/resumed and refused 0" >> "$P" || true
  touch "$OUT/.mul1val.done"
fi

# boottest: N restarts of the mul1 stack with a smoke each — the
# 4th-boot CudaContextLost discriminator (round 227). MUL1_BOOT_N=4.
# mul1tp1: the v2 pack on ONE rank (TP=1) — the sharding
# discriminator (round 229). The same boundary prompts the matrix
# ran; a coherent output exonerates the sharding, garbage convicts
# the mul1 member set itself. MUL1_TP1=1 opts in.
if want mul1tp1 && ! phase_done mul1tp1; then
  P="$OUT/mul1tp1.md"
  echo "# mul1tp1: the v2 pack on TP=1 — the sharding discriminator" \
    >> "$P"
  MUL1_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,031-name-the-tensor.patch,\
032-name-the-shape.patch,033-dense-width.patch,034-draft-set-mul1.patch"
  S=$(date +%s)
  if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
      DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      TP=1 PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 DRAFTS=0 \
      "PATCHES=$MUL1_PATCHES"; then
    echo "- TP=1 up in $(( $(date +%s) - S )) s" >> "$P"
    for i in 1 2 3 4; do
      case $i in
        1) L="prime 30 (the production-correct control)";;
        2) L="the boundary 36 calmly quietly";;
        3) L="the boundary 37 calmly quietly slowly";;
        4) L="T1 exact 44 (the original kill prompt)";;
      esac
      MBF="$OUT/mul1tp1-$i.json"
      SERVED_MODEL="$SERVED_NAME" BM_VARIANT="$i" \
        python3 - "$MBF" <<'T1PY'
import json, os, sys
i = int(os.environ["BM_VARIANT"])
prompts = {
    1: "List the first eight prime numbers in order, "
       "comma separated, then state the sum.",
    2: "Remember these three codes: alpha, bravo, "
       "charlie. Reply with exactly: codes noted. "
       "calmly quietly.",
    3: "Remember these three codes: alpha, bravo, "
       "charlie. Reply with exactly: codes noted. "
       "calmly quietly slowly.",
    4: "Remember these three codes: alpha-7391, "
       "bravo-2250, charlie-8118. Reply with exactly: "
       "codes noted.",
}
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user",
                         "content": prompts[i]}],
           "temperature": 0, "max_tokens": 512},
          open(sys.argv[1], "w"))
T1PY
      RC=0
      chat "$MBF" > "$OUT/mul1tp1-$i-resp" || RC=$?
      python3 - "$OUT/mul1tp1-$i-resp" "$i" "$L" "$RC" >> "$P" <<'RSPY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    d = {"error": {"message": "unreadable/empty response"}}
rc = sys.argv[4]
if "error" in d:
    print(f"- probe {sys.argv[2]} ({sys.argv[3]}): rc={rc} "
          f"ERROR {d['error']['message'][:40]}")
else:
    m = d["choices"][0]["message"]
    c = m.get("content") or ""
    r = m.get("reasoning_content") or ""
    hit = "codes noted" in c or "codes noted" in r
    prime = "77" in c or "77" in r
    mark = ("COHERENT" if (hit or prime) else "GARBAGE")
    print(f"- probe {sys.argv[2]} ({sys.argv[3]}): rc={rc} "
          f"{mark} content[:60]={repr(c[:60])}")
RSPY
    done
  else
    echo "- TP=1 REFUSED" >> "$P"
  fi
  touch "$OUT/.mul1tp1.done"
fi
# mul1members: the member bisect — the full 028-era member stack vs
# 027+028-only vs no-mul1-extensions, one serve each, the prime
# control + T1 probes per serve (round 230; the corruption is in the
# mul1 forward itself, TP exonerated). MUL1_MEMBERS=1 opts in.
if want mul1members && ! phase_done mul1members; then
  P="$OUT/mul1members.md"
  echo "# mul1members: the member bisect — which member corrupts?" \
    >> "$P"
  BASE_MEMBERS="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch"
  declare -a SETS=() LABELS=()
  SETS+=("$BASE_MEMBERS,027-admit-mul1.patch,028-mul1-tp.patch")
  LABELS+=("027+028 (the sharded loader, no f16/width members)")
  SETS+=("$BASE_MEMBERS,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch")
  LABELS+=("027+028+029+030 (+the f16 plain/format members)")
  SETS+=("$BASE_MEMBERS,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,\
031-name-the-tensor.patch,032-name-the-shape.patch")
  LABELS+=("027-032 (+the naming diagnostics)")
  SETS+=("$BASE_MEMBERS,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,\
031-name-the-tensor.patch,032-name-the-shape.patch,\
033-dense-width.patch,034-draft-set-mul1.patch")
  LABELS+=("027-034 (the full stack — the known-garbage control)")
  s=0
  for SET in "${SETS[@]}"; do
    s=$((s+1))
    L="${LABELS[$((s-1))]}"
    echo "- serve $s: $L" >> "$P"
    S=$(date +%s)
    if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
        DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
        TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 DRAFTS=0 \
        "PATCHES=$SET"; then
      echo "  - up in $(( $(date +%s) - S )) s" >> "$P"
      for i in 1 2; do
        case $i in
          1) LP="prime 30";;
          2) LP="T1 exact 44";;
        esac
        MBF="$OUT/mul1members-$s-$i.json"
        SERVED_MODEL="$SERVED_NAME" PROBE="$i" \
          python3 - "$MBF" <<'MPY'
import json, os, sys
p = int(os.environ["PROBE"])
prompts = {
    1: "List the first eight prime numbers in order, "
       "comma separated, then state the sum.",
    2: "Remember these three codes: alpha-7391, "
       "bravo-2250, charlie-8118. Reply with exactly: "
       "codes noted.",
}
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user",
                         "content": prompts[p]}],
           "temperature": 0, "max_tokens": 512},
          open(sys.argv[1], "w"))
MPY
        RC=0
        chat "$MBF" > "$OUT/mul1members-$s-$i-resp" || RC=$?
        python3 - "$OUT/mul1members-$s-$i-resp" "$s" "$i" \
          "$LP" "$RC" >> "$P" <<'MRPY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    d = {"error": {"message": "unreadable/empty response"}}
if "error" in d:
    print(f"  - serve {sys.argv[2]} probe {sys.argv[3]} "
          f"({sys.argv[4]}): rc={sys.argv[5]} ERROR "
          f"{d['error']['message'][:40]}")
else:
    m = d["choices"][0]["message"]
    c = m.get("content") or ""
    r = m.get("reasoning_content") or ""
    hit = "codes noted" in c or "codes noted" in r
    prime = "77" in c or "77" in r
    mark = ("COHERENT" if (hit or prime) else "GARBAGE")
    print(f"  - serve {sys.argv[2]} probe {sys.argv[3]} "
          f"({sys.argv[4]}): rc={sys.argv[5]} {mark} "
          f"content[:50]={repr(c[:50])}")
MRPY
      done
    else
      echo "  - serve $s REFUSED" >> "$P"
    fi
  done
  touch "$OUT/.mul1members.done"
fi
# mul1widths: the width-disabler matrix — which quantized width
# corrupts? DENSE_BITS/HEAD_BITS=16 forces a class unquantized
# (the tiler re-packs bf16 where the checkpoint has none, and the
# mul1 kernels skip what is not mul1). The probe set: the prime
# control (the coherence witness) + T1 (the crash witness).
# MUL1_WIDTHS=1 opts in.
if want mul1widths && ! phase_done mul1widths; then
  P="$OUT/mul1widths.md"
  echo "# mul1widths: which width corrupts — the dense 5-bit, the" \
    "head 6-bit, or both?" >> "$P"
  MUL1_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,\
031-name-the-tensor.patch,032-name-the-shape.patch,\
033-dense-width.patch,034-draft-set-mul1.patch"
  declare -a CFGS=() LL=()
  CFGS+=("DENSE_BITS=16 HEAD_BITS=4")
  LL+=("dense unquantized, head mul1-6bit")
  CFGS+=("DENSE_BITS=4 HEAD_BITS=16")
  LL+=("dense mul1-5bit, head unquantized")
  CFGS+=("DENSE_BITS=16 HEAD_BITS=16")
  LL+=("both unquantized")
  s=0
  for CFG in "${CFGS[@]}"; do
    s=$((s+1))
    L="${LL[$((s-1))]}"
    echo "- serve $s: $L ($CFG)" >> "$P"
    S=$(date +%s)
    if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
        KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4 \
        TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
        TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 DRAFTS=0 \
        $CFG "PATCHES=$MUL1_PATCHES"; then
      echo "  - up in $(( $(date +%s) - S )) s" >> "$P"
      for i in 1 2; do
        case $i in
          1) LP="prime 30";;
          2) LP="T1 exact 44";;
        esac
        MBF="$OUT/mul1widths-$s-$i.json"
        SERVED_MODEL="$SERVED_NAME" PROBE="$i" \
          python3 - "$MBF" <<'WPY'
import json, os, sys
p = int(os.environ["PROBE"])
prompts = {
    1: "List the first eight prime numbers in order, "
       "comma separated, then state the sum.",
    2: "Remember these three codes: alpha-7391, "
       "bravo-2250, charlie-8118. Reply with exactly: "
       "codes noted.",
}
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user",
                         "content": prompts[p]}],
           "temperature": 0, "max_tokens": 512},
          open(sys.argv[1], "w"))
WPY
        RC=0
        chat "$MBF" > "$OUT/mul1widths-$s-$i-resp" || RC=$?
        python3 - "$OUT/mul1widths-$s-$i-resp" "$s" "$i" \
          "$LP" "$RC" >> "$P" <<'WRPY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    d = {"error": {"message": "unreadable/empty response"}}
if "error" in d:
    print(f"  - serve {sys.argv[2]} probe {sys.argv[3]} "
          f"({sys.argv[4]}): rc={sys.argv[5]} ERROR "
          f"{d['error']['message'][:40]}")
else:
    m = d["choices"][0]["message"]
    c = m.get("content") or ""
    r = m.get("reasoning_content") or ""
    hit = "codes noted" in c or "codes noted" in r
    prime = "77" in c or "77" in r
    mark = ("COHERENT" if (hit or prime) else "GARBAGE")
    print(f"  - serve {sys.argv[2]} probe {sys.argv[3]} "
          f"({sys.argv[4]}): rc={sys.argv[5]} {mark} "
          f"content[:50]={repr(c[:50])}")
WRPY
      done
    else
      echo "  - serve $s REFUSED" >> "$P"
    fi
  done
  touch "$OUT/.mul1widths.done"
fi
# mul1moe: the MoE-path A/B — which expert decode path garbles?
# The default (grouped+fused) vs TF_GLM_MOE_FUSE=0 (unfused) vs
# TF_GLM_MOE_DIRECT=1 (flat picks); the prime control + T1 per
# serve. If every arm garbles identically, the corruption is in
# the shared grouped kernel math under the engine's real shapes,
# not the path routing. MUL1_MOE=1 opts in.
if want mul1moe && ! phase_done mul1moe; then
  P="$OUT/mul1moe.md"
  echo "# mul1moe: the MoE-path A/B — grouped/fused vs unfused vs" \
    "direct" >> "$P"
  MUL1_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,\
031-name-the-tensor.patch,032-name-the-shape.patch,\
033-dense-width.patch,034-draft-set-mul1.patch,\
035-mul1-real-decode-contract.patch,\
036-shared-skip-diagnostic.patch"
  declare -a MOES=() LL=()
  MOES+=("TF_GLM_MOE_FUSE=0")
  LL+=("unfused glue (the default grouped decode)")
  MOES+=("TF_GLM_MOE_DIRECT=1")
  LL+=("direct flat-picks decode")
  # The round-240 arm: the shared expert's DECODE COMPUTE off (the
  # stock TF_GLM_SHARED_EXPERT=0 only removes the side-stream fork
  # while shared() ran inline either way — the desk read). The
  # probe reads the CRASH signature (does the 37-token Xid-31
  # move, vanish, or persist?) and the garbage character.
  MOES+=("TF_GLM_SKIP_SHARED=1")
  LL+=("the shared expert's decode compute OFF (member 036)")
  s=0
  for MOE in "${MOES[@]}"; do
    s=$((s+1))
    L="${LL[$((s-1))]}"
    echo "- serve $s: $L ($MOE)" >> "$P"
    S=$(date +%s)
    if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
        DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
        TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 DRAFTS=0 \
        "$MOE" "PATCHES=$MUL1_PATCHES"; then
      echo "  - up in $(( $(date +%s) - S )) s" >> "$P"
      for i in 1 2; do
        case $i in
          1) LP="prime 30";;
          2) LP="T1 exact 44";;
        esac
        MBF="$OUT/mul1moe-$s-$i.json"
        SERVED_MODEL="$SERVED_NAME" PROBE="$i" \
          python3 - "$MBF" <<'MPY'
import json, os, sys
p = int(os.environ["PROBE"])
prompts = {
    1: "List the first eight prime numbers in order, "
       "comma separated, then state the sum.",
    2: "Remember these three codes: alpha-7391, "
       "bravo-2250, charlie-8118. Reply with exactly: "
       "codes noted.",
}
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user",
                         "content": prompts[p]}],
           "temperature": 0, "max_tokens": 512},
          open(sys.argv[1], "w"))
MPY
        RC=0
        chat "$MBF" > "$OUT/mul1moe-$s-$i-resp" || RC=$?
        python3 - "$OUT/mul1moe-$s-$i-resp" "$s" "$i" \
          "$LP" "$RC" >> "$P" <<'MRPY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    d = {"error": {"message": "unreadable/empty response"}}
if "error" in d:
    print(f"  - serve {sys.argv[2]} probe {sys.argv[3]} "
          f"({sys.argv[4]}): rc={sys.argv[5]} ERROR "
          f"{d['error']['message'][:40]}")
else:
    m = d["choices"][0]["message"]
    c = m.get("content") or ""
    r = m.get("reasoning_content") or ""
    hit = "codes noted" in c or "codes noted" in r
    prime = "77" in c or "77" in r
    mark = ("COHERENT" if (hit or prime) else "GARBAGE")
    print(f"  - serve {sys.argv[2]} probe {sys.argv[3]} "
          f"({sys.argv[4]}): rc={sys.argv[5]} {mark} "
          f"content[:50]={repr(c[:50])}")
MRPY
      done
    else
      echo "  - serve $s REFUSED" >> "$P"
    fi
  done
  touch "$OUT/.mul1moe.done"
fi
# mul1real: the real-bytes GPU decode contract — the v2 pack's OWN
# expert bytes through the served grouped kernels, against core's
# float64 reference on the same bytes (round 234; the endgame
# instrument of the elimination ladder: every window level is
# exonerated, the shared kernel is convicted, this separates the
# kernel math from the runtime assembly on the real data). The
# runner rides the image (build-native.sh builds tf-cuda-test);
# the phase execs it with the checkpoint mounted read-only.
if want mul1real && ! phase_done mul1real; then
  P="$OUT/mul1real.md"
  echo "# mul1real: the real-bytes GPU decode contract" \
    "(glm-exl3-real; the kernels vs the f64 reference on the" \
    "checkpoint's own expert bytes)" >> "$P"
  # the contract needs the runner in the image: restart the serve
  # with the FULL member set (035 included) — the restart changes
  # the config fingerprint, the prepare rebuilds the image with
  # tf-cuda-test and the glm-exl3-real command, and the contract
  # runs against the fresh build. The serve itself is unused.
  MUL1_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,\
031-name-the-tensor.patch,032-name-the-shape.patch,\
033-dense-width.patch,034-draft-set-mul1.patch,\
035-mul1-real-decode-contract.patch"
  echo "- the restart carries the full member set (035 in)" >> "$P"
  S=$(date +%s)
  if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
      DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 DRAFTS=0 \
      "PATCHES=$MUL1_PATCHES"; then
    echo "- the serve up in $(( $(date +%s) - S )) s" \
      "(the rebuild includes the runner)" >> "$P"
  else
    echo "- the serve REFUSED with 035 — the contract needs the" \
      "runner: fix the build first" >> "$P"
  fi
  # the image ref: the prepared marker CARRIES it (image=...);
  # parsing the field beats reconstructing the tag from the ref.
  IMAGE_REF=$(sed -n "s/.*image=\([^ ]*\).*/\1/p" \
    "$STATE_DIR/prepared" 2>/dev/null)
  [[ -n "$IMAGE_REF" ]] || IMAGE_REF="${IMAGE_NAME}:commit"
  echo "- the image: $IMAGE_REF" >> "$P"
  # the runner gate: the fingerprint covers the member NAMES, not
  # the bodies — a regenerated member with the same name serves a
  # STALE image (the 012122 void AND again the 110604 one: the
  # probe-ladder 035 body never landed in the image). The gate now
  # hashes the member bodies and compares against the marker's
  # recorded hash: a mismatch forces the prepare, whatever the
  # names say.
  # every name needs the patches/ prefix: the comma-strip only
  # prefixes the first (the 112637 void — cat died on 18 bare
  # names, set -e killed the phase before the hash line).
  MHASH=$(for _m in ${MUL1_PATCHES//,/ }; do
    cat "patches/$_m" 2>/dev/null
  done | shasum | cut -c1-12)
  MHAD=$(sed -n "s/.*mul1real-mhash=\([^ ]*\).*/\1/p" \
    "$STATE_DIR/prepared" 2>/dev/null)
  echo "- the member hash: $MHASH (the marker: ${MHAD:-none})" >> "$P"
  if [[ "$MHASH" != "$MHAD" ]]; then
    echo "- the member bodies moved since the marker: running" \
      "scripts/prepare.sh" >> "$P"
  elif ! docker run --rm --entrypoint sh "$IMAGE_REF" \
      -c "test -x /opt/tensorfold/bin/tf-cuda-test" \
      >/dev/null 2>&1; then
    echo "- the image lacks the runner although the hash matches:" \
      "the build failed — the receipt records it" >> "$P"
  else
    true # the gate green: the image carries this body's runner
  fi
  # the contract runs against a FREE GPU: the serve holds ~80 GiB
  # (the 095134 receipt: cuDevicePrimaryCtxRetain OutOfMemory) —
  # stop the serve after the restart's rebuild has done its job.
  ./scripts/stop.sh >/dev/null 2>&1 || true
  echo "- the serve stopped for the contract's free GPU" >> "$P"
  if [[ "$MHASH" != "$MHAD" ]]; then
    echo "- the prepare for the moved bodies runs NOW" >> "$P"
    S2=$(date +%s)
    # prepare.sh reads PATCHES from the environment; the phase's
    # own member set must ride it (the 024044 void: the prepare
    # staged config.sh's default 18 and the runner's command was
    # unknown — member 035 was not in the tree the build compiled).
    PATCHES="${MUL1_PATCHES//,/ }" \
      ./scripts/prepare.sh >> "$OUT/prepare-for-runner.log" 2>&1
    echo "- the prepare rc=$? in $(( $(date +%s) - S2 )) s" >> "$P"
    IMAGE_REF=$(sed -n "s/.*image=\([^ ]*\).*/\1/p" \
      "$STATE_DIR/prepared" 2>/dev/null)
    echo "- the image now: $IMAGE_REF" >> "$P"
    # record the hash the build compiled, so the next window's gate
    # compares against what is IN the image
    echo "mul1real-mhash=$MHASH" >> "$STATE_DIR/prepared"
  fi
  if ! docker image inspect "$IMAGE_REF" >/dev/null 2>&1; then
    echo "- the image $IMAGE_REF is absent: run the prepare" \
      "first" >> "$P"
  else
    HF_SNAP="$HF_CACHE/hub/models--Mia-AiLab--\
GLM-5.3-Flash-EXL3-v2-4bpw/snapshots"
    SNAP=$(ls "$HF_SNAP" 2>/dev/null | head -1)
    if [[ -z "$SNAP" ]]; then
      echo "- the v2 checkpoint snapshot is missing under" \
        "$HF_SNAP" >> "$P"
    else
      # THE SYNTHETIC BASELINE FIRST: the repo's own glm-exl3
      # command (D=512/N=256/E=12, random bytes) has never run on
      # this GB10 — no receipt exists (the results/ sweep). GB10's
      # 128 SMs >= high_sm_min(96) puts mul1 decode on the k8
      # narrow kernels (k8_nt4/k8_nt2). A crash there convicts the
      # k8 path on OUR OWN instrument, no real data involved; a
      # green run clears the path at the synthetic shape and the
      # real contract's shape control takes the shape question.
      S=$(date +%s)
      docker run --rm --gpus all \
        --entrypoint /opt/tensorfold/bin/tf-cuda-test \
        "$IMAGE_REF" glm-exl3 \
        > "$OUT/mul1real-baseline.log" 2>&1
      BRC=$?
      echo "- the synthetic baseline (glm-exl3) rc=$BRC in" \
        "$(( $(date +%s) - S )) s" >> "$P"
      tail -3 "$OUT/mul1real-baseline.log" >> "$P" 2>/dev/null
      S=$(date +%s)
      # CUDA_LAUNCH_BLOCKING: the async error surfaces AT the launch
      # and names the faulting kernel (the 104633/114602 receipts
      # only ever said cuStreamSynchronize — no kernel name).
      docker run --rm --gpus all \
        -e CUDA_LAUNCH_BLOCKING=1 \
        -v "$HF_CACHE:/root/.cache/huggingface:ro" \
        --entrypoint /opt/tensorfold/bin/tf-cuda-test \
        "$IMAGE_REF" glm-exl3-real \
        > "$OUT/mul1real-runner.log" 2>&1
      RC=$?
      echo "- the runner rc=$RC in $(( $(date +%s) - S )) s" >> "$P"
      echo "- the runner's output tail:" >> "$P"
      tail -20 "$OUT/mul1real-runner.log" | sed 's/^/    /' >> "$P"
      if [[ $RC -eq 0 ]]; then
        echo "- PASS glm-exl3-real: the kernels decode the real" \
          "expert bytes within the float64 tolerance" >> "$P"
      else
        echo "- FAIL glm-exl3-real: the kernels differ from the" \
          "f64 reference on the real bytes — the diff IS the" \
          "bug; the receipt tail above carries the largest" \
          "difference line" >> "$P"
      fi
    fi
  fi
  touch "$OUT/.mul1real.done"
fi

if want moec && ! phase_done moec; then
  P="$OUT/moec.md"
  echo "# moec: the full MoE-block contract (glm-exl3-moe; the" \
    "engine's real routing vs the f64 reference on the v2" \
    "checkpoint's own bytes)" >> "$P"
  # the same member set the mul1real phase carries: the moec command
  # rides the runner the mul1real phase builds, so the member list
  # MUST match mul1real's (the body-hash gate compares the same
  # marker field — a different list would fight the marker).
  MUL1_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,\
031-name-the-tensor.patch,032-name-the-shape.patch,\
033-dense-width.patch,034-draft-set-mul1.patch,\
035-mul1-real-decode-contract.patch,\
036-shared-skip-diagnostic.patch,\
037-moe-block-contract.patch"
  # the restart rebuilds the image with the runner (member 037's
  # command rides the same binary), then the serve stops for the
  # contract's free GPU — the same flow mul1real runs.
  S=$(date +%s)
  if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
      DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 DRAFTS=0 \
      "PATCHES=$MUL1_PATCHES"; then
    echo "- the restart carries the full member set (037 in)" >> "$P"
    echo "- the serve up in $(( $(date +%s) - S )) s" >> "$P"
    IMAGE_REF=$(sed -n "s/.*image=\([^ ]*\).*/\1/p" \
      "$STATE_DIR/prepared" 2>/dev/null)
    [[ -n "$IMAGE_REF" ]] || IMAGE_REF="${IMAGE_NAME}:commit"
    echo "- the image: $IMAGE_REF" >> "$P"
    MHASH=$(for _m in ${MUL1_PATCHES//,/ }; do
      cat "patches/$_m" 2>/dev/null
    done | shasum | cut -c1-12)
    MHAD=$(sed -n "s/.*mul1real-mhash=\([^ ]*\).*/\1/p" \
      "$STATE_DIR/prepared" 2>/dev/null)
    echo "- the member hash: $MHASH (the marker: ${MHAD:-none})" >> "$P"
    if [[ "$MHASH" != "$MHAD" ]]; then
      echo "- the member bodies moved since the marker: running" \
        "scripts/prepare.sh" >> "$P"
    fi
    ./scripts/stop.sh >/dev/null 2>&1 || true
    echo "- the serve stopped for the contract's free GPU" >> "$P"
    if [[ "$MHASH" != "$MHAD" ]]; then
      echo "- the prepare for the moved bodies runs NOW" >> "$P"
      S2=$(date +%s)
      PATCHES="${MUL1_PATCHES//,/ }" \
        ./scripts/prepare.sh >> "$OUT/prepare-moec.log" 2>&1
      echo "- the prepare rc=$? in $(( $(date +%s) - S2 )) s" >> "$P"
      IMAGE_REF=$(sed -n "s/.*image=\([^ ]*\).*/\1/p" \
        "$STATE_DIR/prepared" 2>/dev/null)
      echo "- the image now: $IMAGE_REF" >> "$P"
      echo "mul1real-mhash=$MHASH" >> "$STATE_DIR/prepared"
    fi
    S=$(date +%s)
    # The runner's own progress marks (member 037's stage7-marks.log)
    # land in the campaign dir — a writable mount, or the file dies
    # with the --rm container (the 034701 void: the marks were never
    # captured because the container's filesystem is ephemeral).
    # $OUT is relative; docker demands an absolute host path (the
    # 043821 void: the relative mount was rejected outright). The
    # host core pattern is /campaign/core.%p (round 264: the file-
    # backed core lands IN the campaign dir and the SIGBUS's
    # faulting frame names itself in the backtrace — the marks
    # bracketed every statement; the return-boundary fault left
    # nothing else to read).
    docker run --rm --gpus all \
      -e CUDA_LAUNCH_BLOCKING=1 \
      -v "$HF_CACHE:/root/.cache/huggingface:ro" \
      -v "$PWD/$OUT:/campaign:rw" \
      -w /campaign \
      --entrypoint /opt/tensorfold/bin/tf-cuda-test \
      "$IMAGE_REF" glm-exl3-moe \
      > "$OUT/moec-runner.log" 2>&1
    RC=$?
    echo "- the runner rc=$RC in $(( $(date +%s) - S )) s" >> "$P"
    echo "- the runner's output:" >> "$P"
    cat "$OUT/moec-runner.log" | sed 's/^/    /' >> "$P"
    if [[ $RC -eq 0 ]]; then
      echo "- PASS glm-exl3-moe: the engine's real routing matches" \
        "the f64 reference on the checkpoint's own bytes" >> "$P"
    else
      echo "- FAIL glm-exl3-moe: the routing differs from the f64" \
        "reference — the receipt carries the pick/weight diffs" >> "$P"
    fi
  else
    echo "- the serve REFUSED with 037 — the contract needs the" \
      "runner: fix the build first" >> "$P"
  fi
  touch "$OUT/.moec.done"
fi





if want boottest && ! phase_done boottest; then
  P="$OUT/boottest.md"
  # the same member set the mul1val phase carries (its own MUL1_PATCHES
  # is scoped to that phase; boottest defines its own).
  MUL1_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,027-admit-mul1.patch,028-mul1-tp.patch,\
029-f16-plain.patch,030-f16-format.patch,031-name-the-tensor.patch,\
032-name-the-shape.patch,033-dense-width.patch,034-draft-set-mul1.patch"
  echo "# boottest: the mul1 pack restarted MUL1_BOOT_N=" \
    "${MUL1_BOOT_N:-4} times (one smoke each; no battery)" >> "$P"
  n=0
  while [ "$n" -lt "${MUL1_BOOT_N:-4}" ]; do
    n=$((n + 1))
    S=$(date +%s)
    if restart MODEL_ID="Mia-AiLab/GLM-5.3-Flash-EXL3-v2-4bpw" \
        DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
        TF_GLM_GRAPHS=${MUL1_GRAPHS:-1} TF_GLM_INDEX_SHARE=0 \
        "${CD_PAIRS[@]}" "${BOOT_DRAFTS[@]}" \
        "PATCHES=$MUL1_PATCHES"; then
      echo "- boot $n: up in $(( $(date +%s) - S )) s" >> "$P"
      # the round-181 class: verify the env on the RUNNING container,
      # not the config files (a knob can read fine and forward nowhere).
      DV=$(docker inspect "$CONTAINER_NAME" --format '{{json .Config.Env}}' \
        2>/dev/null | grep -oE '"DRAFTS=[01]"' || true)
      echo "- boot $n: the container env DRAFTS: ${DV:-unset}" >> "$P"
      SM=$(docker logs "$CONTAINER_NAME" 2>&1 | tail -c 4000 \
        | grep -cE "error" || true)
      echo "- boot $n: $SM error line(s) in the serve log" >> "$P"
      XS=$(sudo -n dmesg -T 2>/dev/null | grep -c Xid || true)
      echo "- boot $n: dmesg Xid total: $XS" >> "$P"
      # MUL1_BOOT_DRAFTS: DRAFTS=0 on the boot-test arms too — declared
      # HERE, before the seq/chat branch fork: the round-228 relaunch ran
      # DRAFTS=1 by accident because the declaration sat inside the
      # MUL1_BOOT_CHAT elif branch, which MUL1_BOOT_SEQ windows never
      # execute (the dflash2: 512-rounds lines in rank 1's log proved it).
      BOOT_DRAFTS=""
      if [[ "${MUL1_BOOT_DRAFTS:-1}" == 0 ]]; then
        BOOT_DRAFTS=(DRAFTS=0)
      fi
            # MUL1_BOOT_MATRIX=1: one prompt variant per boot — the T1 request
      # kills every serve on every boot (the round-228 receipt) while the
      # prime prompt is green on every boot; these variants split WHICH
      # part of T1's text is the trigger: the hyphens, the digits, the
      # task shape, or the exact string. Variant 2 is the positive
      # control (T1 exact kills); variant 1 the green control.
      if [[ "${MUL1_BOOT_MATRIX:-0}" == 1 ]]; then
        MBF="$OUT/g-boot-matrix-$n.json"
        SERVED_MODEL="$SERVED_NAME" BM_VARIANT="$n" \
          python3 - "$MBF" <<'BMPY'
import json, os, sys
n = int(os.environ["BM_VARIANT"])
variants = {
    1: ("36 CORRUPT-content control (calmly "
        "quietly — expect the garbage)",
        "Remember these three codes: alpha, bravo, "
        "charlie. Reply with exactly: codes noted. "
        "calmly quietly."),
    2: ("37 CLEAN-content (softly proudly "
        "slowly — the decisive cell: content vs "
        "length at the crash rung)",
        "Remember these three codes: alpha, bravo, "
        "charlie. Reply with exactly: codes noted. "
        "softly proudly slowly."),
    3: ("36 CLEAN-content control (softly "
        "proudly — expect normal)",
        "Remember these three codes: alpha, bravo, "
        "charlie. Reply with exactly: codes noted. "
        "softly proudly."),
    4: ("37 CORRUPT-content control (calmly "
        "quietly slowly — expect the crash)",
        "Remember these three codes: alpha, bravo, "
        "charlie. Reply with exactly: codes noted. "
        "calmly quietly slowly."),
}
label, text = variants[n]
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user", "content": text}],
           "temperature": 0, "max_tokens": 512},
          open(sys.argv[1], "w"))
BMPY
        RC=0
        chat "$MBF" > "$OUT/g-boot-matrix-$n-resp" || RC=$?
        MB=$(content_of "$OUT/g-boot-matrix-$n-resp")
        DL=$(docker logs "$CONTAINER_NAME" 2>&1 | tail -c 3000 \
          | grep -oE "done chatcmpl-[a-f0-9]+ prompt=[0-9]+" \
          | tail -1 | grep -oE "prompt=[0-9]+")
        XS=$(sudo -n dmesg -T 2>/dev/null | grep -c Xid || true)
        echo "- boot $n: variant $n: rc=$RC" \
          "${DL:-no-done-line}" \
          "content '${MB:0:32}' Xid total $XS" >> "$P"
        rm -f "$MBF"
      fi
      # MUL1_BOOT_SEQ=1: the full g3 gate sequence after each smoke
      # (turn1 -> conv -> conv) — the kept-state/resume path is the one
      # structural difference left between the green boottest arms and
      # the faulting g3 arm: it has only ever run on the 4th boot, so
      # the resume path itself is untested on any other boot (round 228).
      if [[ "${MUL1_BOOT_SEQ:-0}" == 1 ]]; then
        # bash has no implicit string join across a backslash: the
        # fragments must concatenate with += (the round-228 window died
        # rc=127 on exactly this — "command not found").
        T1="Remember these three codes: alpha-7391, bravo-2250, "
        T1+="charlie-8118. Reply with exactly: codes noted."
        T2="What were the three codes? Answer with just the three "
        T2+="codes, comma separated."
        SERVED_MODEL="$SERVED_NAME" T1="$T1" python3 - "$OUT" <<'SEQ1'
import json, os, sys
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user", "content": os.environ["T1"]}],
           "temperature": 0, "max_tokens": 1024},
          open(f"{sys.argv[1]}/g-boot-seq-turn1.json", "w"))
SEQ1
        RC=0
        chat "$OUT/g-boot-seq-turn1.json" > "$OUT/g-boot-seq-turn1-resp" \
          || RC=$?
        R1=$(content_of "$OUT/g-boot-seq-turn1-resp")
        SERVED_MODEL="$SERVED_NAME" T1="$T1" T2="$T2" R1="$R1" \
          python3 - "$OUT" <<'SEQ2'
import json, os, sys
msgs = [{"role": "user", "content": os.environ["T1"]},
        {"role": "assistant", "content": os.environ["R1"]},
        {"role": "user", "content": os.environ["T2"]}]
json.dump({"model": os.environ["SERVED_MODEL"], "messages": msgs,
           "temperature": 0, "max_tokens": 1024},
          open(f"{sys.argv[1]}/g-boot-seq-conv.json", "w"))
SEQ2
        RC2=0
        chat "$OUT/g-boot-seq-conv.json" > "$OUT/g-boot-seq-computed" \
          || RC2=$?
        RC3=0
        chat "$OUT/g-boot-seq-conv.json" > "$OUT/g-boot-seq-cached" \
          || RC3=$?
        C=$(content_of "$OUT/g-boot-seq-computed")
        D=$(content_of "$OUT/g-boot-seq-cached")
        echo "- boot $n: the g3 sequence (rcs $RC/$RC2/$RC3):" \
          "turn1 '${R1:0:24}' computed '${C:0:24}'" \
          "cached '${D:0:24}'" >> "$P"
        if [[ -z "$R1" || -z "$C" || -z "$D" ]]; then
          echo "- boot $n: the g3 sequence INCOMPLETE" \
            "(an empty response — the arm's fault signature)" >> "$P"
        fi
        XS=$(sudo -n dmesg -T 2>/dev/null | grep -c Xid || true)
        echo "- boot $n: dmesg Xid total after the seq: $XS" >> "$P"
      elif [[ "${MUL1_BOOT_CHAT:-0}" == 1 ]]; then
        CH=$(mktemp)
        SERVED_MODEL="$SERVED_NAME" python3 - "$CH" <<'CHPY'
import json, os, sys
json.dump({"model": os.environ["SERVED_MODEL"],
           "messages": [{"role": "user", "content":
             "List the first eight prime numbers in order, comma"
             " separated, then state the sum."}],
           "temperature": 0, "max_tokens": 512},
          open(sys.argv[1], "w"))
CHPY
        R=$(chat "$CH" | content_of || true)
        echo "- boot $n: the post-smoke chat: '${R:0:40}'" >> "$P"
        rm -f "$CH"
        XS=$(sudo -n dmesg -T 2>/dev/null | grep -c Xid || true)
        echo "- boot $n: dmesg Xid total after the chat: $XS" >> "$P"
      fi
    else
      echo "- boot $n: REFUSED" >> "$P"
      break
    fi
  done
fi


if want opval && ! phase_done opval; then
  log "=== opval (the knob scan's one live lever: TF_GLM_OVERLAP_PIECES"
  log "2 vs the 3 default vs 6 — the exchange granularity behind the"
  log "34%-waits + 13%-exchange buckets; the GRAPHS ground)"
  P="$OUT/44-opval.md"; : > "$P"
  echo "# opval (the OVERLAP_PIECES A/B/C: pieces=2, 3 (the default," \
    "the BASE), 6; each a timed restart + the bench matrix; the" \
    "witness recorded per arm — the piece count re-cuts the row-split" \
    "exchange boundaries, so a moved sha is a RECEIPT (the reduce" \
    "order), not a void; the quality leg is the battery cells)" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_opval.md" >> "$P"
  echo "- the scan: docs/KNOB_SCAN_20261227.md (the one live lever)" \
    >> "$P"
  echo "- the anatomy: the round-218 cont receipt (the side-stream" \
    "waits 34% + the exchange group 13% — the buckets the piece" \
    "count reshapes)" >> "$P"
  op_cell() {  # $1 label, $2 the pieces value ("3" = the BASE)
    local label="$1" pieces="$2" S E loaded
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
        TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 \
        "TF_GLM_OVERLAP_PIECES=$pieces"; then
      E=$(date +%s)
      loaded=$(docker logs "$CONTAINER_NAME" 2>&1 \
        | { grep -oE "loaded in [0-9.]+s" || true; } | tail -1)
      echo "## pieces=$pieces ($label) — wall $((E-S)) s, engine" \
        "${loaded:-\"(no loaded-in line)\"}" >> "$P"
      echo "- server: $(serve_line)" >> "$P"
      echo "- $(roce_state)" >> "$P"
      # the arm witness: the piece count in the container env (the
      # round-204 lesson: the container env is the truth)
      local EP
      EP=$(docker inspect "$CONTAINER_NAME" \
        --format "{{range .Config.Env}}{{println .}}{{end}}" \
        | grep "^TF_GLM_OVERLAP_PIECES=" | head -1)
      echo "- the env witness: ${EP:-UNSET}" >> "$P"
      echo "$EP" | grep -q "TF_GLM_OVERLAP_PIECES=$pieces" || die \
        "opval: the pieces=$pieces arm's container env reads" \
        "'$EP' — the distinguishing input failed"
      # the greedy witness recorded per arm (the boot smoke prints
      # into $LOG — the round-216 void's lesson)
      local W
      W=$(grep -oE "witness sha holds \([0-9a-f]{8}" "$LOG" \
        | tail -1)
      echo "- the boot witness: ${W:-NOT SAMPLED}" >> "$P"
      bench_perf "opval-$label" "$OUT/opval-$label" 4 >> "$P"
    else
      echo "## pieces=$pieces ($label) — REFUSED (the prepare/start" \
        "log's tail):" >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "opval: the pieces=$pieces arm's serve refused"
    fi
  }
  # ---- the arms: BASE (the 3 default) first, then the two flips;
  # BASE-last repeats re-ground the order drift (the round-149 map)
  op_cell base-first 3
  op_cell pieces2 2
  op_cell pieces6 6
  op_cell base-last 3
  touch "$OUT/.opval.done"
fi

if want qkvval && ! phase_done qkvval; then
  log "=== qkvval (the 026 member's trial: the EXL3 linear row cap"
  log "128 -> 512 — the projections 134 ms + the output_projection"
  log "fills 185 ms ride the lifted path; the §2 gates + the battery)"
  P="$OUT/45-qkvval.md"; : > "$P"
  echo "# qkvval (the 026 member: rows512 — the admission-policy lift" \
    "to the row-general EXL3 linear kernels; the arm ON the store+026," \
    "the §2 gates + hardmode + the vision + the bench + the c4probe" \
    "prefill cells; the greedy witness 80cc3802 gates bit-safety)" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_qkvbatch.md" >> "$P"
  echo "- the anatomy: the round-220 cont clean wall (the projections" \
    "134 + the output_projection 185 = ~27% of the main-stream wall;" \
    "the mul1 128-row batching is the only serial-copy chain left)" \
    >> "$P"
  # the value cell: the c4probe form (the chunk4096 battery's probe,
  # already in the phase library — the round-218 lesson: rides chat()
  # so the auth wrapper applies)
  qkvprobe() {  # $1 depth tokens; the d12288 multi-chunk cell
    local d="$1"
    local req="$OUT/qkv-$d-req.json" t0 el resp pt
    if [[ ! -f "$req" ]]; then
      python3 - "$req" "$FILL_WORDS" "$d" <<'CEOF'
import json, random, sys
req, words = sys.argv[1], sys.argv[2].split()
depth = int(sys.argv[3])
random.seed(77 + depth)
n = max(depth // 2, 1)
body = " ".join(words[i % len(words)] +
                (f"-{i % 89}" if i % 13 == 0 else "")
                for i in range(n))
q = ("Write a 300-word technical summary of a harbor crane's"
     " maintenance cycle. Do not use any formatting.")
prompt = q if depth == 0 else body + "\n\n" + q
json.dump({"model": "GLM-5.3-Flash-EXL3",
           "messages": [{"role": "user", "content": prompt}],
           "temperature": 0, "max_tokens": 256}, open(req, "w"))
CEOF
    fi
    t0=$(date +%s.%N)
    resp=$(chat "$req" 900)
    [[ $? -eq 0 ]] || die "qkvval: the d$d probe failed"
    el=$(python3 -c "print(f'{$(date +%s.%N)-$t0:.1f}')")
    pt=$(printf '%s' "$resp" | python3 -c \
      "import json,sys; print(json.load(sys.stdin)['usage']['prompt_tokens'])")
    printf '%ss (%s prompt tokens)' "$el" "$pt"
  }
  # ---- the ON arm: the store + 026 (one arm — the A side is the
  # standing ground: the opval battery's base cells measured THIS
  # WEEK on the same GRAPHS ground are the OFF side)
  QKV_PATCHES="001-absorb-mma.patch,002-exl3prompt.patch,\
003-fp8-pages.patch,004-packed-s2.patch,008-loaddirect.patch,\
010-tools256.patch,012-zmoe-fuse.patch,013-zprompt.patch,\
023-launchsync.patch,026-qkvbatch.patch"
  qkv_arm() {
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 \
      "PATCHES=$QKV_PATCHES"; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- server: $(serve_line)" >> "$P"
    echo "- $(roce_state)" >> "$P"
    # the arm witness: the member reached the image — PATCHES is
    # consumed at PREPARE time and never enters the container env, and
    # the campaign log carries the prepared: line ONLY when prepare
    # actually ran (a cached prepare prints nothing). The always-current
    # source: the staged overlay dir (prepare.sh re-stages it from the
    # named PATCHES on every prepare, real or cached) + the image tag's
    # own build order.
    local EP
    EP=$(ls image/patches/ 2>/dev/null | grep -c "026-qkvbatch" || true)
    echo "- the patch witness: the staged overlay carries 026:" \
      "$([ "$EP" -ge 1 ] && echo YES || echo NO)" >> "$P"
    [ "$EP" -ge 1 ] || die "qkvval: the staged overlay lacks 026" \
      "— the member did not reach the image (the round-204 lesson)"
    local W
    W=$(grep -oE "witness sha holds \\([0-9a-f]{8}" "$LOG" | tail -1)
    echo "- the boot witness: ${W:-NOT SAMPLED}" >> "$P"
    echo "$W" | grep -q "80cc3802" || die \
      "qkvval: the boot witness moved ($W) — the row-cap lift" \
      "broke bit-safety; the member voids"
    # the §2 gates + the battery + the value cells
    run_gates qkv DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB=6 \
      TF_GLM_GRAPHS=1 TF_GLM_INDEX_SHARE=0 \
      "PATCHES=$QKV_PATCHES" || die "qkvval: the gates failed"
    bench_perf "qkvval" "$OUT/qkvval" 4 >> "$P"
    local D0 D4K D12K
    D0=$(qkvprobe 0)
    D4K=$(qkvprobe 4096)
    D12K=$(qkvprobe 12288)
    echo "- the prefill walls: d0 ${D0}; d4096 ${D4K}; d12288 ${D12K}" \
      >> "$P"
    echo "- THE VALUE NUMBER: d12288 ${D12K} vs the opval BASE's" \
      "11.4 s (the round-220 arm A ground; the same-week same-ground" \
      "OFF side)" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "qkvval: the ON arm's serve refused"
  fi
  }
  qkv_arm
  touch "$OUT/.qkvval.done"
fi

if want cardbattery && ! phase_done cardbattery; then
  log "=== cardbattery (the standing full-performance-card battery:"
  log "the LONG perf grid + hardmode at parallel 2, then the needle"
  log "at parallel 1 in its own run; the card stitches both sessions)"
  P="$OUT/37-cardbattery.md"; : > "$P"
  echo "# cardbattery (the standing full card: --perf --perf-preset long" \
    "--hardmode at --parallel 2 + the needle 20-cell grid at --parallel 1;" \
    "the card stitches the two sessions)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_cardbattery.md" >> "$P"
  echo "- the concurrency policy (the (user) round-197 ruling): hardmode" \
    "parallel 2 (the wall speed + the cross-session read), needle" \
    "parallel 1 (never concurrent long prefills — the round-197 crash" \
    "was two concurrent ~288K prefills killing both ranks)" >> "$P"
  BV=$("$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" --version \
    2>/dev/null); BV=${BV##* }
  echo "- the bench version: ${BV:-UNKNOWN}" >> "$P"
  case "$BV" in
    3.2.*) : ;;
    *) echo "- REFUSED: the bench is not 3.2.x" >> "$P"
       die "cardbattery: bench version mismatch (${BV:-none})" ;;
  esac
  # the standing restart: the promoted config; the #5679 knobs ride it
  echo "## the standing restart (the promoted config)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "cardbattery: the qualification arm refused to serve"
  fi
  # ---- part 1: the battery (perf long + hardmode; parallel 2)
  echo "## part 1: the battery (perf long + hardmode; --parallel 2)" >> "$P"
  mkdir -p "$OUT/cb1"
  BRC=0
  PYTHONUNBUFFERED=1 "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" \
    run \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --format openai \
    --tokenizer "$MODEL_ID" \
    --seed 42 --perf --perf-preset long --hardmode \
    --parallel 2 --timeout 240 --no-live \
    --label "cardbattery-battery" --output-dir "$OUT/cb1" \
    --json-file "$OUT/cb1/result.json" \
    2>&1 | tee "$OUT/cb1/bench.log" &
    TEEPID=$!
    ( tail -f "$OUT/cb1/bench.log" >> "$LOG" ) & TAILPID=$!
    wait $TEEPID || BRC=$?
    kill $TAILPID 2>/dev/null || true
  echo "- the battery exit: $BRC" >> "$P"
  [[ $BRC -ne 0 ]] && echo \
    "- NOTE: the battery exited $BRC (the receipt may be partial; no" \
    "re-dating from a partial)" >> "$P" || true
  BATTERY_RID=$(python3 -c "
import json
try:
    print(json.load(open('$OUT/cb1/result.json'))['run_id'])
except Exception:
    print('')")
  echo "- the battery run id: $BATTERY_RID" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/cb1/result.json'))
    s = d.get('scores', {})
    print('- final_score:', s.get('final_score'),
          '(total', s.get('total_points'), '/',
          s.get('max_points'), ')')
    t = (s.get('throughput') or {}).get('results') or []
    print('- the long-grid cells:', len(t))
    for r in t:
        print('  d%(depth)s c%(concurrency)s:' % r,
              'pp', round(r['pp_tps'], 1), 'tg',
              round(r['tg_tps'], 1), 'ttft',
              round(r['ttft_ms']), 'ms')
except Exception as e:
    print('- the scores parse failed:', e)
" >> "$P" 2>&1 || true
  # ---- part 2: the needle at parallel 1 (its own run; thinking-on;
  # the engine-log capture rides — the round-197 method)
  echo "## part 2: the needle (20 cells; --parallel 1; thinking-on)" >> "$P"
  LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  echo "- the engine log line position at the start: $LOGPOS" >> "$P"
  mkdir -p "$OUT/cb2"
  NRC=0
  PYTHONUNBUFFERED=1 "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" \
    run \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --format openai \
    --tokenizer "$MODEL_ID" \
    --seed 42 --needle --needle-only \
    --parallel 1 --timeout 240 --no-live \
    --label "cardbattery-needle" --output-dir "$OUT/cb2" \
    --json-file "$OUT/cb2/result.json" \
    2>&1 | tee "$OUT/cb2/bench.log" | tail -12 || NRC=$?
  echo "- the needle exit: $NRC" >> "$P"
  NEEDLE_RID=$(python3 -c "
import json
try:
    print(json.load(open('$OUT/cb2/result.json'))['run_id'])
except Exception:
    # the json side-file is not always written (the 2026-12-20 void):
    # the run_saved event in the bench log carries the run id —
    # use it.
    import re
    try:
        log = open('$OUT/cb2/bench.log').read()
        m = re.search(r'\"run_id\": \"([^\"]+)\"', log)
        print(m.group(1) if m else '')
    except Exception:
        print('')")
  echo "- the needle run id: $NEEDLE_RID" >> "$P"
  # the needle's verdict: the bench writes the run's own md (the
  # round-213 lesson: the needle run type has NEVER written
  # result.json in either campaign — the md is the verdict carrier).
  # The result.json path stays first; the md summary is the fallback
  # that ALWAYS exists when the run completed.
  python3 -c "
import glob, json, re
try:
    d = json.load(open('$OUT/cb2/result.json'))
    n = d.get('scores', {})
    print('- the needle:', n.get('retrieved'), '/', n.get('total'),
          '| errors:', n.get('errors'),
          '| incomplete:', n.get('incomplete'))
except Exception:
    mds = glob.glob('$OUT/cb2/2026/*/*' + '$NEEDLE_RID' + '*.md') or \
          glob.glob('$OUT/cb2/2026/*/*.md')
    if not mds:
        print('- the needle: NO VERDICT CARRIER FOUND (no result.json,'
              ' no run md) — the leg is NOT measured')
        raise SystemExit
    md = open(mds[0]).read()
    m = re.search(r'\*\*Retrieval Accuracy:\*\* ([0-9.]+%) \((\d+)/(\d+)\)', md)
    if m:
        print('- the needle (the run md):', m.group(2), '/',
              m.group(3), '=', m.group(1), '-', mds[0].split(chr(47))[-1])
    else:
        print('- the needle md found but no accuracy line -',
              mds[0].split(chr(47))[-1])
" >> "$P" 2>&1 || true
  echo "## the engine's lines during the needle cells" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | tail -n +"$((LOGPOS + 1))" \
    | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
    | grep -iE "error|warning|refus|reject" | head -20 \
    | cut -c1-190 | sed 's/^/  /' >> "$P"
  echo "- (the full delta: $OUT/cb2-engine.log)" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | tail -n +"$((LOGPOS + 1))" > "$OUT/cb2-engine.log"
  # ---- the card: stitch BOTH run ids (the desk-proven form)
  if [ -n "$BATTERY_RID" ] && [ -n "$NEEDLE_RID" ]; then
    echo "## the card (stitched: the battery + the needle)" >> "$P"
    mkdir -p "$OUT/card" docs
    if "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" card \
        --run "$BATTERY_RID" --run "$NEEDLE_RID" \
        --hardware "2x NVIDIA GB10 (unified memory, 128 GB each)" \
        -o "$OUT/card/results-card.svg" 2>&1 | tail -3 >> "$P"; then
      cp "$OUT/card/results-card.svg" docs/results-card.svg
      echo "- the card: docs/results-card.svg (stitched from both" \
        "runs; the README embed updates in the digest sitting)" >> "$P"
    else
      echo "- the card render FAILED (the svg absent; the README keeps" \
        "the old card until a clean render)" >> "$P"
    fi
  else
    echo "- the card: SKIPPED (a run id missing — the battery rc=$BRC," \
      "the needle rc=$NRC)" >> "$P"
  fi
  touch "$OUT/.cardbattery.done"
fi

# RETIRED (the round-202 hunt closed): giantlaunchsync stays callable by
# name; it no longer rides the PHASES default.
if want giantlaunchsync && ! phase_done giantlaunchsync; then
  log "=== giantlaunchsync (the giant-cell faulting-kernel instrument: the"
  log "522K-column store-arm load with TF_GLM_LAUNCH_SYNC=1 — the sync-each" \
    "instrument names the kernel that faults IN EXECUTION; the" \
    "round-139 method, the round-201 bisect's next step)"
  P="$OUT/39-giantlaunchsync.md"; : > "$P"
  echo "# giantlaunchsync (the giant-cell faulting-kernel instrument:" \
    "the two back-to-back 522K cells — the round-198 boundary — under" \
    "TF_GLM_LAUNCH_SYNC=1; the first failing sync names the kernel" \
    "faulting IN EXECUTION instead of the sticky 700 naming the" \
    "launch AFTER the fault)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_giantlaunchsync.md" >> "$P"
  echo "- the crash surface: the fp8-pages marriage's E4M3 page path" \
    "carries the defect (the round-201 three-arm table); the store" \
    "grew 844->1684 pages per giant cell; page-pressure ruled out" \
    "(2,680 free at the d50 crash vs ~1,020 needed)" >> "$P"
  echo "- the instrument: TF_GLM_LAUNCH_SYNC=1 syncs the stream after EVERY" \
    "launch (the 023-launchsync member; the knob rides the store inert" \
    "in every other window); the sync-each cost is ~seconds a prefill" \
    "(~3,000 launches in a 432K prefill; the round-139 receipt's" \
    "instrument) — the window's wall is the battery's plus that" >> "$P"
  # ---- the store arm at the promoted config, the knob ON (SKIPPED when
  # GLSAN_SAN=1: the sync-each arm is 3-for-3 on the d50 boundary and its
  # kill criterion is exhausted — the round-202-cont-4/5 receipts; the
  # sanitizer window runs ONLY the sanitizer arm)
  if [[ "${GLSAN_SAN:-}" != 1 ]]; then
  echo "## the store arm (the promoted config; TF_GLM_LAUNCH_SYNC=1)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_GLM_LAUNCH_SYNC=1; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    SYNCLINE=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -c \
      "TF_GLM_LAUNCH_SYNC" || true)
    echo "- the knob reached the engine (launch.zig reads it lazily at the" \
      "first launch; a zero-count is the env-forward path failing —" \
      "check the container env before trusting a clean run)" >> "$P"
    docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | grep -c "TF_GLM_LAUNCH_SYNC=1" > "$OUT/syncenv.txt" 2>/dev/null || true
    SYNCENV=$(cat "$OUT/syncenv.txt" 2>/dev/null || echo CHECK-FAILED)
    echo "- the container env carries TF_GLM_LAUNCH_SYNC=1: $SYNCENV" >> "$P"
  else
    echo "- REFUSED (the prepare/start log tail):" >> "$P"
    tail -6 "$LOG" | sed "s/^/  /" >> "$P"
    die "giantlaunchsync: the store arm refused to serve"
  fi
  fi
  # ---- GLSAN_SAN=1: rank 1 under compute-sanitizer memcheck (the round-139
  # KSHARD_SAN method, applied to the serve): the report names the faulting
  # ADDRESS and the nearest allocation, which settles whose buffer the
  # walk-off touched (the RoCE gathers staging, the page table, the
  # kept-state page, or the fixed arena). One instrumented rank keeps the
  # RoCE handshake unsynchronized; TF_GLM_LAUNCH_SYNC stays unset in this
  # mode (the sanitizer serializes and subsumes it — the round-139 lesson).
  # The sanitizer ships in the BUILD image only (the runtime image does not,
  # and the build image has NO /opt/tensorfold — the round-202-cont-5
  # refusal: rank 1 died before its first instrumented API call because the
  # engine binary does not exist there). THE FIX: a derived image on the
  # worker — the runtime image + the sanitizers own tree COPYed in at /san
  # (42 MB; the engine binary bytes are unchanged so the ranks' program
  # fingerprint still agrees; desk-checked: the binary is /san/compute-
  # sanitizer — the tree copies WITHOUT its bin/ prefix). RANK1_WRAP then
  # runs compute-sanitizer from /san directly.
  if [[ "${GLSAN_SAN:-}" == 1 ]]; then
    log "giantlaunchsync: GLSAN_SAN=1 — building the sanitizer-derived image"
    echo "## the sanitizer arm (GLSAN_SAN=1; rank 1 under" \
      "compute-sanitizer)" >> "$P"
    SANIMG="glm53-native-tf-san:${TF_RESOLVED_REF:-commit}"
    mkdir -p /tmp/glsan-san
    # the build image retagged short: the COPY --from line stays under the
    # 80-col ratchet (the heredoc emits the Dockerfile literally)
    docker tag nvcr.io/nvidia/pytorch:26.07-py3 tfbuild:src
    cat > /tmp/glsan-san/Dockerfile <<DOCKEOF
FROM glm53-native-tf:commit
COPY --from=tfbuild:src /usr/local/cuda/compute-sanitizer /san
DOCKEOF
    docker build -q -t "$SANIMG" /tmp/glsan-san \
      || die "giantlaunchsync: the derived sanitizer image build failed"
    echo "- the derived image: $SANIMG (the runtime image + the sanitizers" \
      "tree at /san; the engine bytes unchanged)" >> "$P"
    docker save "$SANIMG" | ssh -o BatchMode=yes "$WORKER" docker load \
      || die "giantlaunchsync: the derived image ship to the worker failed"
    # the restart: rank 1 under the sanitizer via RANK1_WRAP+RANK1_IMAGE
    ./scripts/stop.sh < /dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        RANK1_IMAGE="$SANIMG" \
        RANK1_WRAP="/san/compute-sanitizer \
          --log-file /tmp/glsan-rank1.log --error-exitcode 99"; then
      echo "- load $(( $(date +%s) - S )) s (rank 1 under the sanitizer;" \
        "the serve syncs)" >> "$P"
      echo "- the serve line: $(serve_line)" >> "$P"
    else
      echo "- REFUSED (the sanitizer arm refused to serve):" >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "giantlaunchsync: the sanitizer arm refused to serve"
    fi
    SANLOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
    echo "- the engine log line position at the sanitizer arms start:" \
      "$SANLOGPOS" >> "$P"
    mkdir -p "$OUT/san"
    SRC=0
    PYTHONUNBUFFERED=1 "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" run \
      --base-url "http://127.0.0.1:$PORT/v1" \
      --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
      --format openai \
      --tokenizer "$MODEL_ID" \
      --seed 42 --needle --needle-only --needle-lengths 1 \
      --needle-depths 5 \
      --parallel 1 --timeout 1200 --no-live \
      --label "giantlaunchsync-san" --output-dir "$OUT/san" \
      --json-file "$OUT/san/result.json" \
      2>&1 | tee "$OUT/san/bench.log" &
      TEEPID=$!
      ( tail -f "$OUT/san/bench.log" >> "$LOG" ) & TAILPID=$!
      wait $TEEPID || SRC=$?
      kill $TAILPID 2>/dev/null || true
    echo "- the sanitizer-arm bench exit: $SRC (the timeout is 1200 s:" \
      "the sanitizers overhead is ~5x — the round-202-cont-6 run cut every" \
      "request at 240 s before its response landed; the prefills ran ~800 s" \
      "each and COMPLETED — the client left first)" >> "$P"
    echo "## rank 0s lines during the sanitizer cells" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((SANLOGPOS + 1))" \
      | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
      | grep -iE "error|warning|kv pool" | head -20 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((SANLOGPOS + 1))" > "$OUT/san-engine-r0.log"
    ssh -o BatchMode=yes "$WORKER" "docker logs $CONTAINER_NAME 2>&1" \
      > "$OUT/san-engine-r1.log" 2>/dev/null || true
    echo "## rank 1s lines during the sanitizer cells" >> "$P"
    grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
      "$OUT/san-engine-r1.log" \
      | grep -iE "error|warning|kv pool|READY" | head -20 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
    # the report: rank 1 wrote it inside its container at /tmp/glsan-rank1.log
    ssh -o BatchMode=yes "$WORKER" \
      "docker cp $CONTAINER_NAME:/tmp/glsan-rank1.log /tmp/ 2>/dev/null" \
      "head -80 /tmp/glsan-rank1.log 2>/dev/null" \
      > "$OUT/glsan-rank1.log" 2>/dev/null || true
    SANN=$(grep -c "^=========" "$OUT/glsan-rank1.log" 2>/dev/null || echo "?")
    SANLINES=$(wc -l < "$OUT/glsan-rank1.log" 2>/dev/null || echo 0)
    echo "- the sanitizer report lines: $SANLINES" \
      "($SANN error sections)" >> "$P"
    echo "## THE SANITIZER REPORT (the faulting ADDRESS + the" \
      "nearest allocation)" >> "$P"
    # set-e-proof: the log may be absent (the container rm-d at the stop
    # before the cp ran — the round-202-cont-6 rc=141), and head exits 1 on
    # a missing file under pipefail
    head -60 "$OUT/glsan-rank1.log" 2>/dev/null \
      | cut -c1-190 | sed 's/^/  /' >> "$P" || true
    cp "$OUT/san-engine-r1.log" "$OUT/glsan-rank1.log" 2>/dev/null || true
    echo "- NOTE: the sanitizers own report file rides the docker-logs" \
      "capture when the container is rm-d before the cp (the stderr" \
      "stream IS the report: san-engine-r1.log carries it complete)" >> "$P"
  fi

  # ---- the two back-to-back 522K cells (the round-198 boundary); SKIPPED
  # when GLSAN_SAN=1 (the sanitizer arm ran its own cells above; the plain
  # arm is 3-for-3 and its kill criterion is exhausted)
  if [[ "${GLSAN_SAN:-}" != 1 ]]; then
  LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  echo "- the engine log line position at the start: $LOGPOS" >> "$P"
  mkdir -p "$OUT/gls"
  GRC=0
  PYTHONUNBUFFERED=1 "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" \
    run \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --format openai \
    --tokenizer "$MODEL_ID" \
    --seed 42 --needle --needle-only --needle-lengths 1 \
    --needle-depths 5 \
    --parallel 1 --timeout 240 --no-live \
    --label "giantlaunchsync" --output-dir "$OUT/gls" \
    --json-file "$OUT/gls/result.json" \
    2>&1 | tee "$OUT/gls/bench.log" &
    TEEPID=$!
    ( tail -f "$OUT/gls/bench.log" >> "$LOG" ) & TAILPID=$!
    wait $TEEPID || GRC=$?
    kill $TAILPID 2>/dev/null || true
  echo "- the bench exit: $GRC (1 = the crash reproduced under sync-each" \
    "— THE INSTRUMENT NAMES THE KERNEL; 0 = the two cells completed" \
    "clean — the sync-each timing dodged the race, the instrument" \
    "re-arms at the next giant boundary)" >> "$P"
  echo "## the engine's lines during the cells (THE RECEIPT: the" \
    "TF_GLM_LAUNCH_SYNC line names the kernel + the launch number)" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | tail -n +"$((LOGPOS + 1))" \
    | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
    | grep -iE "error|warning|TF_GLM_LAUNCH_SYNC|kv pool" | head -30 \
    | cut -c1-190 | sed 's/^/  /' >> "$P"
  echo "- (the full delta: $OUT/gls-engine.log)" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | tail -n +"$((LOGPOS + 1))" > "$OUT/gls-engine.log"
  # BOTH RANKS are the receipt (round 202 cont. 3: the fault sat on the
  # WORKER host's docker logs the whole time — rank 0 only notices).
  ssh -o BatchMode=yes "$WORKER" "docker logs $CONTAINER_NAME 2>&1" \
    > "$OUT/gls-engine-rank1.log" 2>/dev/null || true
  R1LINES=$(wc -l < "$OUT/gls-engine-rank1.log" 2>/dev/null || echo 0)
  echo "- the rank-1 log captured: $OUT/gls-engine-rank1.log" \
    "($R1LINES lines)" >> "$P"
  echo "## rank 1s lines during the cells (the faulting rank" \
    "historically)" >> "$P"
  grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
    "$OUT/gls-engine-rank1.log" \
    | grep -iE "error|warning|TF_GLM_LAUNCH_SYNC|kv pool" \
    | head -20 \
    | cut -c1-190 | sed 's/^/  /' >> "$P"
  # set-e-proof: grep -c exits 1 on ZERO matches and pipefail kills the phase
  # (the round-202-cont-4 void: the receipt stopped here and the sanitizer arm
  # never ran) — the count defaults to 0 when the greps find nothing.
  SYNCFAULT=$(cat "$OUT/gls-engine.log" "$OUT/gls-engine-rank1.log" \
    2>/dev/null | grep -c "faulted IN EXECUTION" || true)
  echo "- the IN-EXECUTION fault lines (both ranks): ${SYNCFAULT:-0}" >> "$P"
  if [ "${SYNCFAULT:-0}" -gt 0 ]; then
    echo "## THE FAULTING KERNEL (the verdict line)" >> "$P"
    grep "faulted IN EXECUTION" "$OUT/gls-engine.log" | head -4 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
  fi
  touch "$OUT/.giantlaunchsync.done"
  fi
fi

# RETIRED (the round-202 hunt closed): giantroce stays callable by
# name; it no longer rides the PHASES default.
if want giantroce && ! phase_done giantroce; then
  log "=== giantroce (the RoCE-gather A/B on the d50 boundary: the"
  log "promoted config vs TF_ROCE=0 — the actor is the RoCE" \
    "collective or the copy path; the round-202-cont-7 matrix)"
  P="$OUT/40-giantroce.md"; : > "$P"
  echo "# giantroce (the RoCE-gather A/B on the giant-cell d50 boundary:" \
    "arm 1 the promoted config (the fault must reproduce — it is" \
    "4-for-4), arm 2 TF_ROCE=0 on both ranks (the NCCL fallback; the" \
    "actor splits: the RoCE path vs the copy path/kept-state lifecycle)" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_giantroce.md" >> "$P"
  echo "- the attribution matrix (round 202 cont. 7): the unsanitized" \
    "serve fires at d50 3-for-3; sync-each fires 3-for-3 (the launch" \
    "path is clean); the sanitizer NEVER fires through d50+d75 — the" \
    "fault is a race on rank 1 riding the copy path or the RoCE" \
    "collective, needing unsanitized timing" >> "$P"
  giantroce_cells() { # $1 the tag; the 522K column at all five depths
    local tag=$1
    local LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
    echo "- the engine log line position at the start: $LOGPOS" >> "$P"
    mkdir -p "$OUT/gr-$tag"
    local RC=0
    PYTHONUNBUFFERED=1 \
      "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" run \
      --base-url "http://127.0.0.1:$PORT/v1" \
      --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
      --format openai \
      --tokenizer "$MODEL_ID" \
      --seed 42 --needle --needle-only --needle-lengths 1 \
      --needle-depths 5 \
      --parallel 1 --timeout 240 --no-live \
      --label "giantroce-$tag" --output-dir "$OUT/gr-$tag" \
      --json-file "$OUT/gr-$tag/result.json" \
      2>&1 | tee "$OUT/gr-$tag/bench.log" &
      local TEEPID=$!
      ( tail -f "$OUT/gr-$tag/bench.log" \
        >> "$LOG" ) & local TAILPID=$!
      wait $TEEPID || RC=$?
      kill $TAILPID 2>/dev/null || true
    echo "- the $tag arm bench exit: $RC" >> "$P"
    echo "## the $tag arm rank 0s lines during the cells" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((LOGPOS + 1))" \
      | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
      | grep -iE "error|warning|kv pool" | head -20 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((LOGPOS + 1))" > "$OUT/gr-$tag-engine-r0.log"
    ssh -o BatchMode=yes "$WORKER" "docker logs $CONTAINER_NAME 2>&1" \
      > "$OUT/gr-$tag-engine-r1.log" 2>/dev/null || true
    echo "## the $tag arm rank 1s lines during the cells (the faulting" \
      "rank historically)" >> "$P"
    grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
      "$OUT/gr-$tag-engine-r1.log" \
      | grep -iE "error|warning|kv pool|RoCE" | head -20 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
  }
  # ---- arm 1: the promoted config (RoCE on; the fault MUST reproduce)
  echo "## arm 1: the promoted config (RoCE on; the fault must reproduce)" \
    >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 | grep -m1 "RoCE all-gather" \
      >> "$P" 2>/dev/null || true
  else
    echo "- REFUSED (the prepare/start log tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "giantroce: the arm-1 (roce-on) refused to serve"
  fi
  giantroce_cells rocon
  # ---- arm 2: TF_ROCE=0 on both ranks (the NCCL fallback)
  echo "## arm 2: TF_ROCE=0 on both ranks (the NCCL fallback; the actor" \
    "splits: the RoCE path vs the copy path/kept-state lifecycle)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_ROCE=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 | grep -m1 "RoCE all-gather" \
      >> "$P" 2>/dev/null || true
    docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | grep -c "TF_ROCE=0" > "$OUT/gr-roce-env.txt" 2>/dev/null || true
    RENV=$(cat "$OUT/gr-roce-env.txt" 2>/dev/null || echo CHECK-FAILED)
    echo "- the rank-0 container env carries TF_ROCE=0: $RENV" >> "$P"
    FMT="{{range .Config.Env}}{{println .}}{{end}}"
    R1ENV=$(ssh -o BatchMode=yes "$WORKER" \
      "docker inspect $CONTAINER_NAME --format '$FMT' | grep -c TF_ROCE=0" \
      2>/dev/null || echo CHECK-FAILED)
    echo "- the rank-1 container env carries TF_ROCE=0: $R1ENV" >> "$P"
  else
    echo "- REFUSED (the prepare/start log tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "giantroce: the arm-2 (roce-off) refused to serve"
  fi
  giantroce_cells roceoff
  # ---- the verdict
  echo "## the verdict" >> "$P"
  echo "- arm 1 (roce-on): the fault MUST reproduce (4-for-4 entering" \
    "this window); a clean run VOIDs the arm — re-verify before" \
    "reading" >> "$P"
  echo "- arm 2 (roce-off): the fault DIES = the RoCE path is the actor" \
    "(the fix targets the gathers receive-side staging or its" \
    "doorbell/proxy race on rank 1); the fault PERSISTS = the copy" \
    "path/kept-state lifecycle is the actor (the next instrument: the" \
    "pre-clear-between-cells A/B); the fault MOVES = both participate" \
    >> "$P"
  touch "$OUT/.giantroce.done"
fi

# RETIRED (the round-202 hunt closed): giantshare stays callable by
# name; it no longer rides the PHASES default.
if want giantshare && ! phase_done giantshare; then
  log "=== giantshare (the kept-state-lifecycle A/B on the d50"
  log "boundary: the shared-page store (TF_KV_SHARE=16, the" \
    "promoted mode) vs the copy-out store (TF_KV_SHARE empty)" \
    "- the actor is the page lifecycle or the fp8 page path" \
    "below the mode split; the round-202-cont-10 receipt)"
  P="$OUT/41-giantshare.md"; : > "$P"
  echo "# giantshare (the kept-state-lifecycle A/B on the giant-cell d50" \
    "boundary: arm 1 the promoted shared-page store TF_KV_SHARE=16" \
    "(the fault must reproduce — it is 6-for-6), arm 2 the copy-out" \
    "store TF_KV_SHARE empty (the pool pages free back between cells;" \
    "the actor splits: the shared-page lifecycle vs the fp8 page path" \
    "below the mode split)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_giantshare.md" >> "$P"
  echo "- the attribution matrix (round 202 cont. 10): the RoCE path is" \
    "CLEARED (TF_ROCE=0 verified in both containers' env persisted at" \
    "the identical d50 boundary — same 432,118-token crash, same store" \
    "progression 844->1684); sync-each never caught a launch fault" \
    "(the launch path is clean); the sanitizer never fired — the" \
    "actor is the fp8-pages kept-state lifecycle" >> "$P"
  giantshare_cells() { # $1 the tag; the 522K column at all five depths
    local tag=$1
    local LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
    echo "- the engine log line position at the start: $LOGPOS" >> "$P"
    mkdir -p "$OUT/gs-$tag"
    local RC=0
    PYTHONUNBUFFERED=1 \
      "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" run \
      --base-url "http://127.0.0.1:$PORT/v1" \
      --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
      --format openai \
      --tokenizer "$MODEL_ID" \
      --seed 42 --needle --needle-only --needle-lengths 1 \
      --needle-depths 5 \
      --parallel 1 --timeout 240 --no-live \
      --label "giantshare-$tag" --output-dir "$OUT/gs-$tag" \
      --json-file "$OUT/gs-$tag/result.json" \
      2>&1 | tee "$OUT/gs-$tag/bench.log" &
      local TEEPID=$!
      ( tail -f "$OUT/gs-$tag/bench.log" \
        >> "$LOG" ) & local TAILPID=$!
      wait $TEEPID || RC=$?
      kill $TAILPID 2>/dev/null || true
    echo "- the $tag arm bench exit: $RC" >> "$P"
    echo "## the $tag arm rank 0s lines during the cells" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((LOGPOS + 1))" \
      | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
      | grep -iE "error|warning|kv pool" | head -20 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((LOGPOS + 1))" > "$OUT/gs-$tag-engine-r0.log"
    ssh -o BatchMode=yes "$WORKER" "docker logs $CONTAINER_NAME 2>&1" \
      > "$OUT/gs-$tag-engine-r1.log" 2>/dev/null || true
    echo "## the $tag arm rank 1s lines during the cells (the faulting" \
      "rank historically)" >> "$P"
    grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
      "$OUT/gs-$tag-engine-r1.log" \
      | grep -iE "error|warning|kv pool" | head -20 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
  }
  # ---- arm 1: the promoted shared-page store (the fault MUST reproduce)
  echo "## arm 1: the promoted config (TF_KV_SHARE=16 the shared-page" \
    "store; the fault must reproduce)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | grep "TF_KV_SHARE" >> "$P" 2>/dev/null || true
  else
    echo "- REFUSED (the prepare/start log tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "giantshare: the arm-1 (share16) refused to serve"
  fi
  giantshare_cells share16
  # ---- arm 2: the copy-out store (TF_KV_SHARE empty; pages free back)
  echo "## arm 2: TF_KV_SHARE empty (the copy-out store; the pool pages" \
    "free back between cells — the store column stays 0 and free" \
    "returns up; the actor splits: the shared-page lifecycle vs the" \
    "fp8 page path below the mode split)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_KV_SHARE=; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | grep -c "TF_KV_SHARE=$" > "$OUT/gs-share-env.txt" \
      2>/dev/null || true
    SENV=$(cat "$OUT/gs-share-env.txt" 2>/dev/null || echo CHECK-FAILED)
    echo "- the rank-0 container env carries TF_KV_SHARE EMPTY: $SENV" \
      >> "$P"
    FMT="{{range .Config.Env}}{{println .}}{{end}}"
    R1ENV=$(ssh -o BatchMode=yes "$WORKER" \
      "docker inspect $CONTAINER_NAME --format '$FMT'" \
      " | grep -c 'TF_KV_SHARE=$'" \
      2>/dev/null || echo CHECK-FAILED)
    echo "- the rank-1 container env carries TF_KV_SHARE EMPTY: $R1ENV" \
      >> "$P"
  else
    echo "- REFUSED (the prepare/start log tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "giantshare: the arm-2 (copyout) refused to serve"
  fi
  giantshare_cells copyout
  # ---- the verdict
  echo "## the verdict" >> "$P"
  echo "- arm 1 (share16): the fault MUST reproduce (6-for-6 entering" \
    "this window); a clean run VOIDs the arm — re-verify before" \
    "reading" >> "$P"
  echo "- arm 2 (copyout): the column RUNS CLEAN (5/5) = the" \
    "shared-page adoption path is the actor (the fix targets the" \
    "pool page adopt/cover path under the fp8-pages marriage; the" \
    "design then weighs a targeted repair vs the copy-out trade);" \
    "the column FAULTS at d50 too = the actor is BELOW the mode" \
    "split — the fp8-pages page path itself under giant prefills" \
    "(the next instrument narrows to the page bytes); the fault" \
    "MOVES = both participate" >> "$P"
  touch "$OUT/.giantshare.done"
fi

if want sharequal && ! phase_done sharequal; then
  log "=== sharequal (the copy-out mode qualified through the standing"
  log "gates + the resume-cost measurement — the giantshare verdict"
  log "names the shared-page store as the giant-cell actor; the"
  log "copy-out shape is the user-visible solve candidate)"
  P="$OUT/42-sharequal.md"; : > "$P"
  echo "# sharequal (the copy-out mode TF_KV_SHARE empty: the standing" \
    "gates + the volley/resume cost + hardmode + the vision + the" \
    "needle gate 348K/15-15 + the 522K column + the value bracket)" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_sharequal.md" >> "$P"
  echo "- the actor receipt (round 202 cont. 11): the copy-out arm ran" \
    "the full 522K column 5/5 CLEAN at 100% — the first 100%" \
    "giant-column read on the fp8-pages mode; the promoted" \
    "shared-page arm reproduced 7-for-7" >> "$P"
  BV=$("$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" --version \
    2>/dev/null); BV=${BV##* }
  echo "- the bench version: ${BV:-UNKNOWN}" >> "$P"
  case "$BV" in
    3.2.*) : ;;
    *) echo "- REFUSED: the bench is not 3.2.x" >> "$P"
       die "sharequal: bench version mismatch (${BV:-none})" ;;
  esac
  # ---- part 1: the serve + the §2 gates (g1-g5) — run_gates restarts
  # with the gated config itself and verifies the env before the gates
  echo "## part 1: the serve (the promoted config + TF_KV_SHARE empty)" \
    >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
      TF_KV_SHARE=; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    E0=$(docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | grep -c "TF_KV_SHARE=$" 2>/dev/null || true)
    echo "- the rank-0 container env carries TF_KV_SHARE EMPTY: $E0" \
      >> "$P"
    FMT="{{range .Config.Env}}{{println .}}{{end}}"
    E1=$(ssh -o BatchMode=yes "$WORKER" \
      "docker inspect $CONTAINER_NAME --format '$FMT'" \
      " | grep -c 'TF_KV_SHARE=$'" 2>/dev/null || echo CHECK-FAILED)
    echo "- the rank-1 container env carries TF_KV_SHARE EMPTY: $E1" \
      >> "$P"
    [[ "$E0" == 1 && "$E1" == 1 ]] || die \
      "sharequal: the copy-out env did not reach both ranks"
  else
    echo "- REFUSED (the prepare/start log tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "sharequal: the copy-out serve refused"
  fi
  echo "## part 1b: the §2 content gates (g1-g5; the same server — the" \
    "gates ride the verified serve via --no-restart; g3's resume gate" \
    "exercises the copy-out resume path directly)" \
    >> "$P"
  SQCFG=(DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    TF_KV_SHARE=)
  run_gates sharequal --no-restart "${SQCFG[@]}"
  # ---- re-serve the copy-out config: the gates' LAST internal restart
  # (g3) leaves ITS serve up — parts 2-6 must not ride a different
  # engine than part 1 verified (the round-202-cont-13/14 voids rode
  # exactly that). The re-serve's env check repeats the part-1 gate.
  echo "## the re-serve (the copy-out config; the gates' g3 restart" \
    "left the defaults engine up)" >> "$P"
  S=$(date +%s)
  if restart "${SQCFG[@]}"; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    E0=$(docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | grep -c "TF_KV_SHARE=$" 2>/dev/null || true)
    FMT="{{range .Config.Env}}{{println .}}{{end}}"
    E1=$(ssh -o BatchMode=yes "$WORKER" \
      "docker inspect $CONTAINER_NAME --format '$FMT'" \
      " | grep -c 'TF_KV_SHARE=$'" 2>/dev/null || echo CHECK-FAILED)
    echo "- the env check after the re-serve: rank-0 $E0, rank-1 $E1" \
      >> "$P"
    [[ "$E0" == 1 && "$E1" == 1 ]] || die \
      "sharequal: the re-serve lost the copy-out env"
  else
    echo "- REFUSED (the prepare/start log tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "sharequal: the re-serve refused"
  fi
  # ---- part 2: the concurrent 4-prefix volley + the resume cost
  echo "## part 2: the volley + the resume cost (the round-133-cont-74" \
    "anchors: the shared-page aggregate 7.41 s; the host store's" \
    "12.29 s — the copy-out mode's win to give back)" >> "$P"
  LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  mark() {
    echo "- --- $1 ---" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((LOGPOS + 1))" \
      | grep -iE "prompt cache|store|keep|evict|resumed|kv pool" \
      | tail -4 | cut -c1-170 | sed 's/^/  /' >> "$P"
    LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  }
  for i in 1 2 3 4; do
    bf="$OUT/sq-cc$i.json"
    FILL_WORDS="$FILL_WORDS" python3 -c "
import json, os, sys
words = os.environ['FILL_WORDS'].split(); off = int(sys.argv[1])
fill = ' '.join(
    w if i % 11 == 0 else w + f'-{(i + off) % 89}'
    for i, w in ((i, words[i % len(words)])
                 for i in range(4096 // 4)))
json.dump({'model': 'X', 'temperature': 0, 'max_tokens': 1,
           'messages': [{'role': 'user',
                         'content': fill + ' Name three colors.'}]},
          open(sys.argv[2], 'w'))
" "$((i * 7))" "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c "
import json, sys
try: print(json.load(sys.stdin)['data'][0]['id'])
except Exception: print('')")
    python3 -c "import json,sys
b=json.load(open(sys.argv[1])); b['model']=sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    T=$(curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" --data @"$bf" \
      -o "$OUT/sq-cc$i.json.out" -w "%{time_starttransfer}" \
      2>/dev/null || echo 0)
    echo "- cc$i cold ttft_wall ${T}s" >> "$P"
  done
  mark "after the 4 colds (did all four keep?)"
  T=$(curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H "Content-Type: application/json" --data @"$OUT/sq-cc1.json" \
    -o "$OUT/sq-solo.json" -w "%{time_starttransfer}" \
    2>/dev/null || echo 0)
  echo "- cc1 WARM SOLO ttft_wall ${T}s (the round-133 receipt:" \
    "1.841 s on the shared-page mode)" >> "$P"
  mark "after the solo warm (the copy-out resume: the host store serves it)"
  S=$(date +%s.%N)
  for i in 1 2 3 4; do
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" \
      --data @"$OUT/sq-cc$i.json" -o "$OUT/sq-cc$i-w.json" || true
  done &
  wait
  E=$(date +%s.%N)
  AGG=$(python3 -c "print(f'{$E-$S:.2f}')")
  echo "- the 4 concurrent resumes: $AGG s aggregate (the round-133" \
    "anchors: the shared-page 7.41 s; the host store 12.29 s)" >> "$P"
  mark "after the concurrent warms"
  echo "- the warms' engine lines (cached= is the verdict):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -oE "done chatcmpl-[a-f0-9]+ .*ttft=[0-9.]+" \
    | tail -6 | cut -c1-160 | sed 's/^/  /' >> "$P" || true
  # ---- part 3: hardmode + the battery (perf long; parallel 2)
  echo "## part 3: the battery (perf long + hardmode; --parallel 2)" >> "$P"
  mkdir -p "$OUT/sq-b"
  BRC=0
  PYTHONUNBUFFERED=1 "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" run \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --format openai --tokenizer "$MODEL_ID" \
    --seed 42 --perf --perf-preset long --hardmode \
    --parallel 2 --timeout 240 --no-live \
    --label "sharequal-battery" --output-dir "$OUT/sq-b" \
    --json-file "$OUT/sq-b/result.json" \
    2>&1 | tee "$OUT/sq-b/bench.log" &
    TEEPID=$!
    ( tail -f "$OUT/sq-b/bench.log" >> "$LOG" ) & TAILPID=$!
    wait $TEEPID || BRC=$?
    kill $TAILPID 2>/dev/null || true
  echo "- the battery exit: $BRC" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/sq-b/result.json'))
    s = d.get('scores', {})
    print('- final_score:', s.get('final_score'),
          '(total', s.get('total_points'), '/',
          s.get('max_points'), ')')
    t = (s.get('throughput') or {}).get('results') or []
    print('- the long-grid cells:', len(t))
    for r in t:
        print('  d%(depth)s c%(concurrency)s:' % r,
              'pp', round(r['pp_tps'], 1), 'tg',
              round(r['tg_tps'], 1), 'ttft',
              round(r['ttft_ms']), 'ms')
except Exception as e:
    print('- the scores parse failed:', e)
" >> "$P" 2>&1 || true
  # ---- part 4: the vision suite (the repo's own assets)
  echo "## part 4: the vision suite (the repo's assets; 4/4 must hold)" >> "$P"
  mkdir -p "$OUT/sqvision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/sqvision/vision.json" > "$OUT/sqvision/vision.log" 2>&1 || true
    tail -6 "$OUT/sqvision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  # ---- part 5: the needle gate 348K/15-15 + the 522K column
  echo "## part 5: the needle (the gate 348K/15-15 + the 522K column;" \
    "--parallel 1; the default grid is 4 length steps x 5 depths —" \
    "the first three columns ARE the 15-cell gate: 1024/174,762/" \
    "348,501 tokens; the 522,240 column rides as the mode's" \
    "headline read)" >> "$P"
  LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  echo "- the engine log line position at the start: $LOGPOS" >> "$P"
  mkdir -p "$OUT/sq-n"
  NRC=0
  PYTHONUNBUFFERED=1 "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" run \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --format openai --tokenizer "$MODEL_ID" \
    --seed 42 --needle --needle-only \
    --parallel 1 --timeout 240 --no-live \
    --label "sharequal-needle" --output-dir "$OUT/sq-n" \
    --json-file "$OUT/sq-n/result.json" \
    2>&1 | tee "$OUT/sq-n/bench.log" | tail -12 || NRC=$?
  echo "- the needle exit: $NRC" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/sq-n/result.json'))
    n = d.get('needle') or d.get('scores', {})
    print('- the needle:', n.get('retrieved'), '/', n.get('total'),
          '| errors:', n.get('errors'),
          '| incomplete:', n.get('incomplete'))
    print('- by_length:', n.get('by_length'))
except Exception as e:
    print('- the needle parse failed:', e)
" >> "$P" 2>&1 || true
  echo "## the engine's lines during the needle cells" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 | tail -n +"$((LOGPOS + 1))" \
    | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
    | grep -iE "error|warning|kv pool" | head -20 \
    | cut -c1-190 | sed 's/^/  /' >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 | tail -n +"$((LOGPOS + 1))" \
    > "$OUT/sq-n-engine.log"
  # ---- part 6: the value bracket (the steady-state decode, order-matched)
  echo "## part 6: the value bracket — order-matched (the steady-state" \
    "decode default(1) -> default(2))" >> "$P"
  v136_decode_cell() { local tag; tag=$1
    local bf model S W
    bf=$(mktemp /tmp/sqd.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" | python3 -c "
import json, sys
try: print(json.load(sys.stdin)['data'][0]['id'])
except Exception: print('')" 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" \
      --data @"$bf" -o "$OUT/sq-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json, sys
try:
    d = json.load(open('$OUT/sq-$tag-decode.json'))
    u = d.get('usage', {})
    c = u.get('completion_tokens', 0)
    print('- $tag steady-state decode: %d tokens in ${W} s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (c, c / max(${W}, 1)))
except Exception as e:
    print('- the $tag decode parse failed:', e)" >> "$P"
  }
  v136_decode_cell "default1"
  v136_decode_cell "default2"
  # ---- the verdict
  echo "## the verdict" >> "$P"
  echo "- the copy-out mode QUALIFIES if: the §2 gates PASS + the" \
    "vision 4/4 + the needle gate 348K/15-15 + hardmode holds on" \
    "the v3.2.0 frame; the 522K column rides as the headline (the" \
    "giantshare receipt expects 5/5)" >> "$P"
  echo "- the resume-cost side of the trade: the volley aggregate vs" \
    "the 7.41 s (shared-page) and 12.29 s (host store) anchors;" \
    "the warm-solo vs the 1.841 s anchor" >> "$P"
  echo "- NO default change from this phase alone: the mode switch is" \
    "the user's decision (the cont. 11 ruling); this receipt IS the" \
    "decision's data" >> "$P"
  touch "$OUT/.sharequal.done"
fi


# RETIRED (the round-202 hunt closed): needle522ab stays callable by
# name; it no longer rides the PHASES default.
if want needle522ab && ! phase_done needle522ab; then
  log "=== needle522ab (the giant-cell crash A/B: the store arm vs"
  log "the PRISTINE v1.4.0 arm — the same back-to-back 522K cells)"
  P="$OUT/38-needle522ab.md"; : > "$P"
  echo "# needle522ab (the giant-cell crash A/B: the promoted store arm" \
    "vs the PRISTINE arm; the load is the bench needle's 522K column" \
    "at all five depths (--needle-lengths 1 --needle-depths 5: the" \
    "flags are STEP COUNTS, not values — the round-199 lesson; the" \
    "giant column back to back IS the round-198 crash boundary)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_needle522ab.md" >> "$P"
  BV=$("$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" --version \
    2>/dev/null); BV=${BV##* }
  echo "- the bench version: ${BV:-UNKNOWN}" >> "$P"
  case "$BV" in
    3.2.*) : ;;
    *) echo "- REFUSED: the bench is not 3.2.x" >> "$P"
       die "needle522ab: bench version mismatch (${BV:-none})" ;;
  esac
  # ---- arm 1: the promoted store arm (the standing restart)
  echo "## arm 1: the promoted store arm" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "needle522ab: the store arm refused to serve"
  fi
  arm_cells() { # $1 the tag; the 522K column at all five depths — the
                # round-198 boundary: d0 completed, d25 crashed
    local tag=$1
    local LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
    echo "- the engine log line position at the start: $LOGPOS" >> "$P"
    mkdir -p "$OUT/ab-$tag"
    local RC=0
    PYTHONUNBUFFERED=1 \
      "$HOME/tool-eval-bench/.venv/bin/tool-eval-bench" run \
      --base-url "http://127.0.0.1:$PORT/v1" \
      --model "$SERVED_NAME" \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
      --format openai \
      --tokenizer "$MODEL_ID" \
      --seed 42 --needle --needle-only --needle-lengths 1 \
      --needle-depths 5 \
      --parallel 1 --timeout 240 --no-live \
      --label "needle522ab-$tag" --output-dir "$OUT/ab-$tag" \
      --json-file "$OUT/ab-$tag/result.json" \
      2>&1 | tee "$OUT/ab-$tag/bench.log" &
      local TEEPID=$!
      # the live progress: tail the LOG FILE, not the pipe — `| tail -N`
      # buffers until the process ends (the round-199 lesson: the console
      # showed zero output for 40 min while the bench was working)
      ( tail -f "$OUT/ab-$tag/bench.log" \
        >> "$LOG" ) & local TAILPID=$!
      wait $TEEPID || RC=$?
      kill $TAILPID 2>/dev/null || true
    echo "- the $tag arm bench exit: $RC" >> "$P"
    echo "## the $tag arm engine's lines during the cells" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((LOGPOS + 1))" \
      | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
      | grep -iE "error|warning|refus|reject|kv pool" | head -20 \
      | cut -c1-190 | sed 's/^/  /' >> "$P"
    echo "- (the full delta: $OUT/ab-$tag-engine.log)" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | tail -n +"$((LOGPOS + 1))" > "$OUT/ab-$tag-engine.log"
  }
  arm_cells store
  # ---- arm 2: the PRISTINE arm (PATCHES=""; the fingerprint changes,
  # the image rebuilds; the KV mode is upstream bf16 pages — the receipt
  # records the arm KV difference explicitly)
  echo "## arm 2: the PRISTINE arm (no patches; the upstream KV mode" \
    "-- the fp8-pages marriage is ours; the A/B measures the" \
    "giant-cell crash, not the KV format)" >> "$P"
  S=$(date +%s)
  if restart PATCHES="" DENSE_BITS=4 HEAD_BITS=4 KV_CACHE="" \
      CONTEXT=524288 PARALLEL=4; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail — a refusal IS a" \
      "receipt; the A/B falls back to the store-arm-only read):" >> "$P"
    tail -8 "$LOG" | sed 's/^/  /' >> "$P"
    echo "- the arm-2 verdict: the pristine arm could not serve; the" \
      "attribution rests on arm 1 alone (the two cells' outcome)" >> "$P"
    touch "$OUT/.needle522ab.done"
    exit 0
  fi
  arm_cells pristine
  # ---- arm 3: the store with the fp8-pages path OFF (KV_CACHE unset —
  # the bf16 engine default; the marriage is the only member that needs
  # fp8-on-pages). The decisive bisect: store+fp8 crashes (three
  # instances), pristine+bf16 clean — store+bf16 attributes the crash
  # to the marriage's E4M3 page path (clean) or the store's other
  # members (crash).
  echo "## arm 3: the store with the fp8-pages path OFF (KV_CACHE unset" \
    "-- the bf16 engine default; the bisect: the marriage's E4M3 page" \
    "path vs the store's other members)" >> "$P"
  S=$(date +%s)
  if restart PATCHES= DENSE_BITS=4 HEAD_BITS=4 KV_CACHE="" \
      CONTEXT=524288 PARALLEL=4 TF_GLM_GATHER_POST=0 \
      TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s" >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "needle522ab: the arm-3 (store+bf16) refused to serve"
  fi
  arm_cells storebf16
  # ---- the verdict
  echo "## the verdict" >> "$P"
  echo "- arm 1 (the store): the bench log + the engine log decide —" \
    "a CUDA error in the capture = the store arm reproduces the" \
    "crash; both cells complete = the store arm SURVIVES the" \
    "boundary this time (the load-shape read)" >> "$P"
  echo "- arm 2 (the pristine): the same read — the crash on BOTH" \
    "arms = the defect is upstream's; the store arm alone = the" \
    "store carries it; neither = the earlier faults were" \
    "load-shaped" >> "$P"
  echo "- arm 3 (the store + bf16 KV): crashes = the store's" \
    "NON-marriage members carry it (the marriage exonerated); clean" \
    "= the fp8-pages marriage's E4M3 page path carries it (the" \
    "kept-state interaction on the E4M3 tables — the 006-selist" \
    "class)" >> "$P"
  touch "$OUT/.needle522ab.done"
fi

if want v140val && ! phase_done v140val; then
  log "=== v140val (the sixteenth bump: v1.4.0, the minor gate"
  log "rebase — the graphs path + the per-rank load prefetch arrive;" \
    "the value bracket rides)"
  P="$OUT/32-v140val.md"; : > "$P"
  echo "# v140val (v1.4.0 ebc4d296e + the re-anchored 17-member store;" \
    "the value bracket: the steady-state decode default(1) -> default(2))" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_bump138.md" >> "$P"
  log "v140val: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v140val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.0 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v140-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v140-req.json" > "$OUT/v140-greedy.json" || true
    SHA=$(content_sha "$OUT/v140-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v140val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v138 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v138hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v140val" --output-dir "$OUT/v138hm" --parallel 2 \
    --json-file "$OUT/v138hm/hm.json" > "$OUT/v138hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v138hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v138hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v138vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v138vision/vision.json" > "$OUT/v138vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v138vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v138_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v140d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v140-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v140-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm" >> "$P"
  v138_decode_cell def1
  echo "### the default(2) arm (the bracket's close)" >> "$P"
  v138_decode_cell def2
  echo "## the timed load walls (the loading row's re-take on" \
    "v1.3.10; the #5455 per-rank prefetch may move them)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the v3.2.0 frame" \
    "+ the vision 4/4 + the walls in band = the sixteenth bump QUALIFIES" \
    "(the pin holds at ebc4d296e; the promotion sync follows; the" \
    "release watch's PIN_TAG moves). THE VALUE READ: the steady-state" \
    "probe beyond the ±5% order-matched band with both bracket arms" \
    "agreeing = the decode row re-dates; in-band = no row move, the" \
    "question closes; ANY gate FAIL holds the pin at v1.3.10 until" \
    "understood" >> "$P"
  touch "$OUT/.v140val.done"
fi

if want v141val && ! phase_done v141val; then
  log "=== v141val (the seventeenth bump: v1.4.1, the minor gate"
  log "rebase — #6975 admission refusals + the float32 repetition" \
    "penalty + #2856 batched MTP drafts ride; the value bracket rides)"
  P="$OUT/32-v141val.md"; : > "$P"
  echo "# v141val (v1.4.1 2ff9f5c33 + the re-anchored store + the" \
    "023-launchsync instrument inert; the value bracket: the" \
    "steady-state decode default(1) -> default(2))" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_bump141.md" >> "$P"
  echo "- the carry-forward set: #6975 admission refusals (the giant-cell" \
    "surface's first upstream change since the round-201 bisect)," \
    "float32 repetition_penalty (#3020), #2856 batched MTP drafts;" \
    "TF_GLM_INDEX_SHARE (#7060) stays OFF (knobs-qual candidate)" >> "$P"
  log "v141val: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v141val: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.4.1 engine + the re-anchored" \
    "store + the inert instrument)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v141-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v141-req.json" > "$OUT/v141-greedy.json" || true
    SHA=$(content_sha "$OUT/v141-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v141val: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v141 DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    || true
  echo "## hardmode (the v3.2.0 frame; --parallel 2; NO cross-compare" \
    "with the v3.1.0 chain)" \
    >> "$P"
  mkdir -p "$OUT/v141hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v141val" --output-dir "$OUT/v141hm" --parallel 2 \
    --json-file "$OUT/v141hm/hm.json" > "$OUT/v141hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v141hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v141hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v141vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v141vision/vision.json" > "$OUT/v141vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v141vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v141_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v141d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v141-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v141-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm" >> "$P"
  v141_decode_cell def1
  echo "### the default(2) arm (the bracket's close)" >> "$P"
  v141_decode_cell def2
  echo "## the timed load walls (the loading row's re-take on" \
    "v1.3.10; the #5455 per-rank prefetch may move them)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the v3.2.0 frame" \
    "+ the vision 4/4 + the walls in band = the seventeenth bump" \
    "QUALIFIES (the pin moves to 2ff9f5c33; the promotion sync" \
    "follows; the release watch's PIN_TAG moves). THE VALUE READ: the" \
    "steady-state probe beyond the ±5% order-matched band with both" \
    "bracket arms agreeing = the decode row re-dates; in-band = no row" \
    "move, the question closes; ANY gate FAIL holds the pin at" \
    "ebc4d296e until understood" >> "$P"
  touch "$OUT/.v141val.done"
fi


# ---------------------------------------------------------------------------
# phase: v138cand (SESSION-SPECIFIC; retires with the receipt — the stage
# brief docs/STAGE_BRIEF_bump138.md carries the value gate). The CANDIDATE
# battery: the v138val block on the #5679-restore config (the knob138 arm's
# proven-coherent knobs: TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0) —
# the witness + the gates + the value bracket on the config the promotion
# would ship. The v1.3.8
# bump: the engine is v1.3.8 (fb00ac31, released 2026-12-02, 1,483 commits
# past v1.3.6). The release carries for our line: the multi-host rank
# authentication (#3041 — REQUIRED for our TP=2 two-host pair; the start
# scripts carry the rank secret file), the GLM TP2 RoCE gather fusion +
# the shared-expert side stream with the old-path restore knobs (#5679 —
# a DEFAULT-ON change on our class; the battery's decode row is the value
# question), the routed-TFQ3 TP surface (#5558), the prompt-cache
# why-line metrics (#3703). The old expected headlines (#2843/#2856/
# #3064) are still not in the tag. The v1.3.7 bump was KILLED at void #6
# (the compose's provenance broken at depth) — this bump re-stages
# v1.3.6 -> v1.3.8 directly: the compose via merge-file with the true
# base, the store re-cut against the build's own base (the tag), the
# independent replay verify clean and byte-exact. The fork ground held:
# the fp8-pages marriage stays, the exl3p NBA ground primary at 4 bits,
# the fused-select group stays, the fork's knobs (TF_GLM_MOE_FUSE,
# TF_GLM_ABSORB_MMA, TF_GLM_SHARED_SIDE) ride the union.
# The gates: the same-bits greedy witness 80cc3802... IDENTICAL (the
# TWELFTH -> THIRTEENTH bump), the section-2 content gates, hardmode 94
# on the 3.1.0 frame (must HOLD), the vision 4/4, the walls in band, the
# pool line. The value bracket rides order-matched (the steady-state
# decode probe default(1) -> default(2)): in-band both sides -> no row
# move (the row stands at the round-157 PDL mean 77.3). ANY gate FAIL
# holds the pin at v1.3.6 until understood; the promotion sync follows a
# QUALIFIED verdict.
# ---------------------------------------------------------------------------
if want v138cand && ! phase_done v138cand; then
  log "=== v138cand (the v1.3.8 bump: the multi-host rank auth + the"
  log "gather fusion + the shared-side promotion; the value bracket rides)"
  P="$OUT/32-v138cand.md"; : > "$P"
  echo "# v138cand (v1.3.8 fb00ac31 + the re-anchored 17-member store;" \
    "the value bracket: the steady-state decode default(1) -> default(2))" \
    >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_bump138.md" >> "$P"
  log "v138cand: explicit prepare (the fingerprint moved: TF_COMMIT + the" \
    "patch bodies)"
  if ! scripts/prepare.sh </dev/null >>"$LOG" 2>&1; then die \
    "v138cand: the image rebuild (prepare) failed - see the log"; fi
  echo "## the standing restart (the v1.3.8 engine + the re-anchored" \
    "store)" >> "$P"
  S=$(date +%s)
  if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0; then
    echo "- load $(( $(date +%s) - S )) s (first load after prepare)" \
      >> "$P"
    echo "- the serve line: $(serve_line)" >> "$P"
    N=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -ci \
      "malformed\|BadSetting" || true)
    echo "- strict-TF_ refusal lines at boot: ${N:-0}" >> "$P"
    req_file "$OUT/v138c-req.json" "$REF_PROMPT" '{"max_tokens": 1024}'
    chat "$OUT/v138c-req.json" > "$OUT/v138c-greedy.json" || true
    SHA=$(content_sha "$OUT/v138c-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then WITNESS=IDENTICAL; else
      WITNESS=DIFFERENT; fi
    echo "- the same-bits witness: $WITNESS" >> "$P"
  else
    echo "- REFUSED (the prepare/start log's tail):" >> "$P"
    tail -6 "$LOG" | sed 's/^/  /' >> "$P"
    die "v138cand: the qualification arm refused to serve"
  fi
  echo "## the section-2 content gates" >> "$P"
  run_gates v138c DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    || true
  echo "## hardmode (94 must HOLD on the 3.1.0 frame; --parallel 2)" \
    >> "$P"
  mkdir -p "$OUT/v138hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "v138cand" --output-dir "$OUT/v138hm" --parallel 2 \
    --json-file "$OUT/v138hm/hm.json" > "$OUT/v138hm/hm.log" 2>&1 \
    || true
  grep -o '"final_score": [0-9]*' "$OUT/v138hm/hm.json" \
    >> "$P" 2>/dev/null || true
  python3 -c "
import json
try:
    d = json.load(open('$OUT/v138hm/hm.json'))
    print('- the bench version: %s' %
          d.get('tool_eval_bench_version', 'NOT RECORDED'))
except Exception: pass
" >> "$P"
  echo "## the vision suite (4/4 must hold)" >> "$P"
  mkdir -p "$OUT/v138vision"
  if [ -f scripts/vision-suite-probe.py ]; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/v138vision/vision.json" > "$OUT/v138vision/vision.log" \
      2>&1 || true
    tail -6 "$OUT/v138vision/vision.log" >> "$P" 2>/dev/null || true
  else
    echo \
      "- the vision-suite runner is MISSING at" \
      "scripts/vision-suite-probe.py" >> "$P"
  fi
  echo "## the value bracket — order-matched (the steady-state decode)" \
    >> "$P"
  v138_decode_cell() {  # $1 tag — the steady-state decode probe per arm
    local tag="$1" bf model S W
    bf=$(mktemp /tmp/v138d.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/v138c-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/v138c-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }
  echo "### the default(1) arm" >> "$P"
  v138_decode_cell def1
  echo "### the default(2) arm (the bracket's close)" >> "$P"
  v138_decode_cell def2
  echo "## the timed load walls (the loading row's re-take on v1.3.8)" \
    >> "$P"
  for r in a b; do
    ./scripts/stop.sh </dev/null >/dev/null 2>&1 || true
    S=$(date +%s)
    restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
      PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 || \
      { echo "- wall $r: the restart REFUSED" >> "$P"; continue; }
    echo "- wall $r: $(( $(date +%s) - S )) s" >> "$P"
  done
  echo "- VERDICT: the same-bits greedy + the gates content-PASS" \
    "+ hardmode holds on the 3.1.0 frame (94)" \
    "+ the vision 4/4 + the walls in band = the v1.3.8 bump QUALIFIES" \
    "on the #5679-restore config" \
    "(the pin moves to fb00ac31; the promotion sync follows; the" \
    "release watch's PIN_TAG moves). THE VALUE READ: the steady-state" \
    "probe beyond the ±5% order-matched band with both bracket arms" \
    "agreeing = the decode row re-dates; in-band = no row move, the" \
    "question closes; ANY gate FAIL holds the pin at v1.3.6 until" \
    "understood" >> "$P"
  touch "$OUT/.v138cand.done"
fi



# ---------------------------------------------------------------------------
# phase: v127val (SESSION-SPECIFIC; retires with the receipt). The v1.2.7
# bump validation: the engine is now v1.2.7 (93a2e93) + the 16-patch stack
# re-anchored (the request-starts build step, the registry_joins
# scale_index context, the router_tile-only Kernels after #2557 removed
# router_part; 021-vision2744 and 022-shared-budgets DROPPED — mainlined
# by #2744/#2793). The receipt: the explicit prepare (the fingerprint
# moved: TF_COMMIT + the patch bodies), the same-bits greedy witness (the
# 80cc3802... sha — the bump must not move the deterministic probes), the
# section-2 content gates at the standing config, one bench pass + the
# steady-state decode probe, ONE hardmode run at the bench harness's
# --parallel 2 (the 95 must hold), the vision suite (4/4), and TWO timed
# load walls. The release carries #2404's request-starts module natively
# (inert at our KV_SHARE=16) and #2557's router_tile-only router — the
# bench row records what they move on our shape.
# pairexval RETIRED (2026-11-23): the #4493/#4619 paired-experts A/B
# CLOSED — the pairing structurally cannot engage on the EXL3 line
# (upstreams own gate cuda_forward_pair.zig:42 requires m.exl3 == null
# and routed.format == .nvfp4; our MoE layers carry m.exl3 != null).
# The A/B read the ON arm at 0/9 pp cells beyond +-5% (witness identical
# on all three arms): the claim is NVFP4-route-scoped by construction.
# The receipt lives in results/campaign-20261123-075710/33-pairexval.md;
# the stage brief docs/STAGE_BRIEF_pairexval.md stays as the design record.

# thinkoffval RETIRED (2026-11-23): the THINKING=0 server default QUALIFIED
# (campaign-20261123-134804 — arm B reasoning 0 on the default request,
# arm C 104 on the override-on, arm D 0 on the override-off, arm E greedy
# IDENTICAL fb6f836b: the override wins both directions; the arm-A void
# receipted — the phase assumed the serve was up; the fix carries in this
# file's history). The config default STAYS 1; the receipt lives in
# results/campaign-20261123-134804/34-thinkoffval.md; the stage brief
# docs/STAGE_BRIEF_thinkoffval.md stays as the design record.

# indexsplitval RETIRED (2026-11-24): the #4510 all-gather skip DOES NOT
# PAY at our shape — the question CLOSED (campaign-20261124-191142: the
# witness 80cc3802 IDENTICAL on all three arms; the pp cells 0/9 beyond
# the +-5% order-matched band, max |delta| 0.19%; the value cells
# d4096/d8192 max |delta| 0.09%). The config default STAYS 2048; the
# indexer all-gather is a small slice of a chunk at our depths (the
# engine's own 1-2% receipt was at 128k depth, outside our profile).
# The receipt lives in results/campaign-20261124-191142/35-indexsplitval.md;
# the stage brief docs/STAGE_BRIEF_indexsplitval.md stays as the design record.

# v135val RETIRED (2026-11-25): the v1.3.5 bump QUALIFIED and PROMOTED
# (campaign-20261125-081420 — the witness 80cc3802 IDENTICAL across the
# ELEVENTH bump; the section-2 gates ALL PASS — the forty-fourth
# consecutive; hardmode 94 HOLDS on the 3.1.0 frame; the vision 4/4; the
# walls 83/83; the value bracket 75.9/75.9 in-band — no decode row move).
# The two hand-merges: 001's initNumerics beside v1.3.5's installGroup
# from-param; 003's join + error arms among the new-family registrations.
# The receipt lives in results/campaign-20261125-081420/32-v135val.md; the
# stage brief docs/STAGE_BRIEF_bump-val.md stays as the design record.


# ---------------------------------------------------------------------------
# one-syncval (round 202 cont. 22): the TF_GLM_DFLASH2_ONE_SYNC=1 A/B —
# docs/STAGE_BRIEF_one-syncval.md. The one v1.4.2 lever that ENGAGES on
# our serve: DFlash2's readback path takes one sync instead of two
# (#5414; the engine's own claim is bytes-identical outputs). The
# three-arm order-matched bracket (the round-161 indexsplitval shape):
# the value cells are the steady-state decode bracket + the ITL
# reading; the greedy witness must stay IDENTICAL on all three arms
# (a moved witness on ANY arm kills the adoption — the arm-distinct
# input IS the knob: the ON arm's env reaches the ranks through
# env_args()'s TF_GLM_* export regex).
if want one-syncval && ! phase_done one-syncval; then
  log "=== one-syncval (the #5414 one-sync readback lever: the"
  log "three-arm order-matched bracket)"
  P="$OUT/33-onesyncval.md"; : > "$P"
  echo "# one-syncval (TF_GLM_DFLASH2_ONE_SYNC=1: the DFlash2 readback" \
    "wait 2 -> 1; the round-141 three-arm shape)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_one-syncval.md" >> "$P"
  echo "- the desk-calibrated constants: the greedy witness 80cc3802…" \
    "(the v142val receipt campaign-20261210-104542 re-grounded it on" \
    "v1.4.2 itself); the arm spread 75.9/73.1 (the ±5% band must" \
    "absorb it); the ITL anchor 14.5 ms/token" >> "$P"
  echo "- the knob's parse surface: cuda_ranks.zig reads it on every" \
    "rank, strictly 0 or 1; the env reaches both ranks through" \
    "env_args()'s TF_GLM_* regex" >> "$P"

  # the bracket arms: default(1) -> ON -> default(2). Each arm: the
  # steady-state decode cell + the ITL reading + the greedy witness.
  # The shared cells function (the v141val decode-cell shape).
  onesync_arm() {  # $1 tag, then the arm's env pairs
    local tag="$1"; shift
    log "one-syncval: the $tag arm"
    if ! restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 "$@"; then
      echo "- the $tag arm REFUSED (the prepare/start log's tail):" \
        >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "one-syncval: the $tag arm refused to serve"
    fi
    echo "### the $tag arm" >> "$P"
    # the ON arm must witness the knob's parse line (the engine logs
    # the DFlash2 one-sync state at boot on rank 0)
    if [[ "$tag" == on ]]; then
      OS=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -cm1 \
        "one.sync\|one_sync" || true)
      echo "- the one-sync state line in the boot log: ${OS:-0} hit(s)" \
        >> "$P"
      echo "- the serve env carries the knob: $(docker exec \
        "$CONTAINER_NAME" env 2>/dev/null | grep -c \
        "^TF_GLM_DFLASH2_ONE_SYNC=1" || true) rank container(s)" >> "$P"
    fi
    # the greedy witness
    req_file "$OUT/os-$tag-req.json" "$REF_PROMPT" \
      '{"max_tokens": 1024}'
    chat "$OUT/os-$tag-req.json" > "$OUT/os-$tag-greedy.json" || true
    SHA=$(content_sha "$OUT/os-$tag-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then echo "- the witness: IDENTICAL" \
      >> "$P"; else echo "- the witness: DIFFERENT — KILL" >> "$P"; fi
    # the steady-state decode cell (the v141val shape: 2048 tokens,
    # greedy, wall incl. prefill)
    local bf model S W
    bf=$(mktemp /tmp/osd.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$bf" -o "$OUT/os-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/os-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
    # the ITL reading (the streaming per-token latency: a streaming
    # request's mean inter-token delta — the anchors' ITL row's own
    # definition). The URL passes through the ENVIRONMENT — the
    # $PORT-in-a-double-quoted-python-string was the second staged
    # defect class (the `if False else` leftover made the first cut
    # dead by construction; the receipt carried no ITL rows).
    OS_URL="http://127.0.0.1:$PORT/v1/chat/completions" \
      OS_MODEL="$model" python3 - <<'OSPY' >> "$P" || true
import json, os, sys, time, urllib.request
body = {"model": os.environ["OS_MODEL"],
        "messages": [{"role": "user", "content":
                      "Count from one to twenty slowly."}],
        "max_tokens": 1024, "temperature": 0, "stream": True}
req = urllib.request.Request(
  os.environ["OS_URL"],
  data=json.dumps(body).encode(),
  headers={"Content-Type": "application/json",
           **({"Authorization": "Bearer " + os.environ["TF_API_KEY"]}
              if os.environ.get("TF_API_KEY") else {})})
t0 = time.time(); deltas = []; last = None
try:
    with urllib.request.urlopen(req, timeout=300) as r:
        for line in r:
            if not line.startswith(b'data: ') or b'[DONE]' in line:
                continue
            now = time.time()
            if last is not None:
                deltas.append(now - last)
            last = now
except Exception as e:
    print('- the ITL probe FAILED: ' + repr(e)); sys.exit(0)
if deltas:
    mean = sum(deltas) / len(deltas) * 1000
    print('- ITL: %.1f ms/token over %d chunks'
          % (mean, len(deltas)))
else:
    print('- the ITL probe: no deltas captured')
OSPY
  }

  echo "## the three arms (order-matched)" >> "$P"
  onesync_arm def1
  onesync_arm on TF_GLM_DFLASH2_ONE_SYNC=1
  onesync_arm def2

  # the §2 gates ride the ON arm's server state (the knob is env-only;
  # the gates' internal restarts RE-APPLY the caller's pairs)
  echo "## the section-2 content gates (the ON arm's config)" >> "$P"
  run_gates os DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
    TF_GLM_DFLASH2_ONE_SYNC=1 \
    || true

  # the vision suite on the ON arm
  echo "## the vision suite (the ON arm; 4/4 must hold)" >> "$P"
  mkdir -p "$OUT/onesync-vision"
  if ! prod_running && docker ps --format "{{.Names}}" \
      | grep -q "^$CONTAINER_NAME$"; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/onesync-vision/vision.json" \
      > "$OUT/onesync-vision/vision.log" 2>&1 || true
    tail -6 "$OUT/onesync-vision/vision.log" >> "$P" \
      2>/dev/null || true
  else
    echo "- SKIP: the ON-arm server is not up (the gates moved it)" \
      >> "$P"
  fi

  echo "- VERDICT: the witness IDENTICAL on all three arms + the §2" \
    "gates PASS + the vision 4/4 + the value cells (the steady-state" \
    "bracket + the ITL) beyond the ±5% order-matched band with both" \
    "bracket arms agreeing = ADOPT (the config default flips to 1);" \
    "in-band = close WITHOUT adoption, the knob stays unset; the" \
    "witness moved on ANY arm or any gate FAIL = KILL" >> "$P"
  touch "$OUT/.one-syncval.done"
fi


# ---------------------------------------------------------------------------
# reqstartsval (round 202 cont. 22): the TF_GLM_REQUEST_STARTS=1 A/B —
# docs/STAGE_BRIEF_reqstartsval.md. The v1.4.2 lever that composes with
# the copy-out store (#3147: prompt passes cut at a request's message
# starts — the round-139 cont. 14-15 warm-turns item UPSTREAM NOW). The
# three-arm order-matched bracket with the round-139 deepened loop
# instrument (a fixed multi-turn conversation; the final turn's TTFT is
# the value cell — the round-139 battery read off2 6194 vs on2 6292 ms
# on the retired shared-page base). The refusal surface is part of the
# instrument: the knob is refused with TF_KV_SHARE above 0 — our
# copy-out default composes, and the ON arm's boot log must witness a
# clean startup on the LIVE serve.
if want reqstartsval && ! phase_done reqstartsval; then
  log "=== reqstartsval (the #3147 request-starts lever: the"
  log "three-arm order-matched bracket, the round-139 loop shape)"
  P="$OUT/34-reqstartsval.md"; : > "$P"
  echo "# reqstartsval (TF_GLM_REQUEST_STARTS=1: prompt passes cut at" \
    "a request's message starts; the round-139 loop instrument on the" \
    "copy-out base)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_reqstartsval.md" >> "$P"
  echo "- the desk-calibrated constants: the greedy witness 80cc3802…" \
    "(the v142val receipt); the warm-resume anchors — the round-139" \
    "off2/on2 pair 6194/6292 ms on the retired shared-page base, the" \
    "copy-out warm-solo 1.134 s (the sharequal receipt); the refusal" \
    "surface: refused with TF_KV_SHARE above 0 or" \
    "--learn-conversations (cuda_env.zig) — the copy-out default" \
    "passes by construction" >> "$P"

  # the loop instrument (the round-139 shape, hardened): a fixed
  # multi-turn conversation; turn 1 fills the history, turn 2 is the
  # value cell (its TTFT reads the warm resume). The loop bodies are
  # FIXED TEXT — no engine-side constants assumed.
  RQ_LOOP_TURN1="Write a 600-word technical briefing about harbor"
  RQ_LOOP_TURN1+=" crane maintenance schedules, inspection intervals,"
  RQ_LOOP_TURN1+=" and the failure modes of wire ropes. Be thorough."
  RQ_LOOP_TURN2="Summarize your briefing in exactly three sentences,"
  RQ_LOOP_TURN2+=" then add one maintenance recommendation for winter."
  # the loop cell's history is a FIXED LONG TEXT (the round-139 shape's
  # ~9-10K loop tokens) carried in turn 1's USER content — NOT a
  # generated reply: the first re-run's turn-1 asked for a 600-word
  # briefing at max_tokens 1024 and the THINKING budget consumed it
  # (40 visible tokens; the history never grew past ~31 prompt tokens
  # at turn 2 — campaign-20261210-154227). A repeat-built text is
  # deterministic, long, and engine-independent; turn 1's output ask
  # is tiny ("acknowledged") so the thinking budget cannot eat the
  # shape. The history floor: the cell DIES the window when turn-2's
  # prompt_tokens land below 4000 — a broken shape cannot burn the
  # ON and def2 arms.
  RQ_LOOP_FILL=$(python3 -c "
print(('The harbor crane maintenance manual section twelve covers '
       'wire rope inspection intervals, drum wear limits, brake '
       'calibration procedure, hydraulic seal replacement, and the '
       'quarterly load-test protocol. ') * 120)")
  rq_loop_cell() {  # $1 tag — turn 1 then turn 2; turn 2's TTFT recorded
    local tag="$1" model
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    # the URL passes through the ENVIRONMENT, not the heredoc body —
    # the quoted heredoc (<<'RQPY') prevents $PORT expansion and the
    # first window died on `InvalidURL: nonnumeric port '$PORT'`
    # (campaign-20261210-150814). RQ_URL is expanded by the shell
    # BEFORE python reads it. The fixed fill text rides RQ_TURN1.
    RQ_URL="http://127.0.0.1:$PORT/v1/chat/completions" \
      RQ_TURN1="$RQ_LOOP_TURN1 $RQ_LOOP_FILL" \
      RQ_TURN2="$RQ_LOOP_TURN2" \
      python3 - "$OUT" "$tag" "$model" <<'RQPY'
import json, os, sys, time, urllib.request
out, tag, model = sys.argv[1:4]
url = os.environ["RQ_URL"]
turn1 = os.environ["RQ_TURN1"]
turn2 = os.environ["RQ_TURN2"]
def post(messages, max_tokens):
    body = {"model": model, "messages": messages,
            "max_tokens": max_tokens, "temperature": 0}
    req = urllib.request.Request(url,
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json",
                 **({"Authorization": "Bearer " + os.environ["TF_API_KEY"]}
                    if os.environ.get("TF_API_KEY") else {})})
    t0 = time.time()
    r = json.load(urllib.request.urlopen(req, timeout=600))
    return r, time.time() - t0
# turn 1: the fill text + the briefing ask — the history is the USER
# content itself (the fixed ~3.9K-token fill), the output ask tiny
r1, w1 = post([{"role": "user", "content": turn1}], 512)
a1 = r1["choices"][0]["message"].get("content") or ""
# turn 2: the THREADED conversation — user turn-1 fill, the
# assistant's turn-1 reply, then the turn-2 question. The two
# single-message requests were the third staging defect (the
# history never threaded; turn-2 saw 31 prompt tokens —
# campaign-20261210-160331's instrument-fault line caught it).
r2, w2 = post([
    {"role": "user", "content": turn1},
    {"role": "assistant", "content": a1},
    {"role": "user", "content": turn2}], 512)
pt2 = r2["usage"]["prompt_tokens"]
line = ("- loop %s: turn1 %d prompt tokens in %.1f s; turn2 "
        "(the value cell) %d prompt tokens in %.1f s wall"
        % (tag, r1["usage"]["prompt_tokens"], w1, pt2, w2))
print(line)
# the instrument self-check: the history floor. Turn-2 must carry
# the turn-1 history (the fill ~3.9K + the reply + the question —
# floor 4000). Below it the shape is broken and the value cell
# measures nothing.
if pt2 < 4000:
    print("- INSTRUMENT FAULT: turn-2's history is %d prompt tokens "
          "(floor 4000) — the loop shape is broken; the window dies"
          % pt2)
    sys.exit(3)
RQPY
    return $?
  }

  # the bracket arms: default(1) -> ON -> default(2). TF_KV_SHARE= rides
  # every pair — the production-matching arm rule (the round-202-cont-16
  # ruling: the testing line's config default stays 16; windows meaning
  # production-matching arms set TF_KV_SHARE= in the restart pairs; the
  # first re-run missed it and the ON arm's OWN refusal caught it —
  # campaign-20261210-154227).
  reqstarts_arm() {  # $1 tag, then the arm's env pairs
    local tag="$1"; shift
    log "reqstartsval: the $tag arm"
    if ! restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_KV_SHARE= "$@"; then
      echo "- the $tag arm REFUSED (the prepare/start log's tail):" \
        >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "reqstartsval: the $tag arm refused to serve"
    fi
    echo "### the $tag arm" >> "$P"
    if [[ "$tag" == on ]]; then
      RS=$(docker exec "$CONTAINER_NAME" env 2>/dev/null \
        | grep -c "^TF_GLM_REQUEST_STARTS=1" || true)
      echo "- the serve env carries the knob on ${RS:-0} rank" \
        "container(s) — the refusal check (cuda_env's" \
        "requestStartsAlone) passed: the serve is UP" >> "$P"
      KS=$(docker exec "$CONTAINER_NAME" env 2>/dev/null \
        | grep -c "^TF_KV_SHARE=$" || true)
      echo "- the copy-out store witness: TF_KV_SHARE EMPTY on" \
        "${KS:-0} rank container(s) — the round-202-cont-16" \
        "production-matching arm" >> "$P"
      RSL=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -cm1 \
        "request.starts\|request_starts" || true)
      echo "- the request-starts state line in the boot log: " \
        "${RSL:-0} hit(s)" >> "$P"
    fi
    req_file "$OUT/rq-$tag-req.json" "$REF_PROMPT" \
      '{"max_tokens": 1024}'
    chat "$OUT/rq-$tag-req.json" > "$OUT/rq-$tag-greedy.json" || true
    SHA=$(content_sha "$OUT/rq-$tag-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then echo "- the witness: IDENTICAL" \
      >> "$P"; else echo "- the witness: DIFFERENT — KILL" >> "$P"; fi
    rq_loop_cell "$tag"
  }

  echo "## the three arms (order-matched)" >> "$P"
  reqstarts_arm def1
  reqstarts_arm on TF_GLM_REQUEST_STARTS=1
  reqstarts_arm def2

  # the §2 gates ride the ON arm's config
  echo "## the section-2 content gates (the ON arm's config)" >> "$P"
  run_gates rq DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 TF_KV_SHARE= \
    TF_GLM_REQUEST_STARTS=1 \
    || true

  # the vision suite on the ON arm
  echo "## the vision suite (the ON arm; 4/4 must hold)" >> "$P"
  mkdir -p "$OUT/reqstarts-vision"
  if ! prod_running && docker ps --format "{{.Names}}" \
      | grep -q "^$CONTAINER_NAME$"; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/reqstarts-vision/vision.json" \
      > "$OUT/reqstarts-vision/vision.log" 2>&1 || true
    tail -6 "$OUT/reqstarts-vision/vision.log" >> "$P" \
      2>/dev/null || true
  else
    echo "- SKIP: the ON-arm server is not up (the gates moved it)" \
      >> "$P"
  fi

  echo "- VERDICT: the witness IDENTICAL on all three arms + the §2" \
    "gates PASS + the vision 4/4 + the loop value cell (turn 2's wall)" \
    "beyond the ±5% order-matched band with both bracket arms agreeing" \
    "= ADOPT (the config default flips to 1); in-band = close WITHOUT" \
    "adoption — the warm-turns class is then measured out on BOTH" \
    "store shapes and the item retires for good; the witness moved on" \
    "ANY arm or any gate FAIL = KILL" >> "$P"
  touch "$OUT/.reqstartsval.done"
fi


# ---------------------------------------------------------------------------
# denseval (round 202 cont. 26): the EAQ Dense v3 pack MEASURE-ONLY —
# docs/STAGE_BRIEF_denseval.md. The (user) decision (2026-12-10):
# measure-only — the PR #6249 compose (the 024 store member) + the
# BobAIDigger dense pack on the TESTING line only; production
# untouched; no anchors row moves; the witness re-cuts ONLY on the ON
# arm (the checkpoint-bits-change class — the two bracket arms must
# AGREE with each other at 80cc3802…). The value bar: hardmode ≥ 94
# with the needle grid intact. The arms: default(1) → DENSE-ON →
# default(2), each the steady-state bracket + hardmode + the needle
# grid + the §2 gates + the vision suite; the ON arm must ALSO log
# the pack-open line (the engine warns when the pack is missing —
# the PR review fix).
if want denseval && ! phase_done denseval; then
  log "=== denseval (the #6249 EXL3 dense-projection pack:"
  log "measure-only, the three-arm order-matched bracket)"
  P="$OUT/35-denseval.md"; : > "$P"
  echo "# denseval (TF_GLM_DENSE_EXL3 + the 024 member: the EAQ Dense" \
    "v3 pack measured on the copy-out serve; MEASURE-ONLY — the" \
    "(user) decision 2026-12-10)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_denseval.md; the decision:" \
    "docs/DECISION_EAQ-dense-v3.md" >> "$P"
  echo "- the desk-calibrated constants: the bracket arms witness" \
    "80cc3802… (the two OFF arms must AGREE — the ON arm MAY move:" \
    "the checkpoint bits change); the arm spread 73.1/75.9 (the" \
    "±5% band); the pack 6.26 GiB MIT, byte-verified against the" \
    "repo SHA256SUMS on BOTH hosts; the pack-open line in the boot" \
    "log is the ON arm load witness" >> "$P"
  DENSE_DIR="/root/.cache/huggingface/hub/models--BobAIDigger"
  DENSE_DIR+="--GLM-5.3-Flash-Dense-EXL3-K6-TensorFold/snapshots/main"
  DENSE_PACK="$DENSE_DIR/dense-exl3-eaq-v3.safetensors"
  DENSE_PACK+=":$DENSE_DIR/dense-exl3-lmhead-eaq-v3.safetensors"
  # The desk-verify guard (the aligned-probe-oracle rule: no assumed
  # constants — the pack is measured against the filesystem of BOTH
  # hosts before any arm runs; the round-202 cont. 37 void caught a
  # one-dash typo (`/` where `--` belongs) that cost the ON arm).
  # The hosts verify the HOST path (/home/giles/.cache/... — the
  # mount source); the ENGINE reads the container path (/root/.cache/
  # ... — the mount destination), so the host path is the mount
  # mapping with the prefix swapped.
  DENSE_HOST="${DENSE_PACK//\/root\/.cache//home/giles/.cache}"
  for _f in ${DENSE_HOST//:/ }; do
    test -r "$_f" || die "denseval: the pack file unreadable on the head: $_f"
    ssh -o BatchMode=yes giles@192.168.2.2 "test -r $_f" 2>/dev/null ||
      die "denseval: the pack file unreadable on the worker: $_f"
  done
  log "denseval: the pack readable on BOTH hosts (the desk guard)"
  # the ON arm's store: the adopted 18 members + the 024 dense-exl3
  # member (the PR #6249 compose; measure-only — NOT the config
  # default; the phase carries the whole list so the OFF arms stay
  # byte-for-byte the standing config)
  PATCHES_DENSE="${PATCHES-} 024-dense-exl3.patch"

  # the bracket arms: default(1) -> DENSE-ON -> default(2). The OFF
  # arms are the standing config byte-for-byte (the PR is bit-inert
  # when unset — the PR own contract).
  denseval_arm() {  # $1 tag; the ON arm carries the pack + the member
    local tag="$1" arm_env=()
    if [[ "$tag" == on ]]; then
      arm_env=(PATCHES="$PATCHES_DENSE" TF_GLM_DENSE_EXL3="$DENSE_PACK")
    fi
    log "denseval: the $tag arm"
    if ! restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_KV_SHARE= "${arm_env[@]}"; then
      echo "- the $tag arm REFUSED (the prepare/start log tail):" \
        >> "$P"
      tail -8 "$LOG" | sed "s/^/  /" >> "$P"
      die "denseval: the $tag arm refused to serve"
    fi
    echo "### the $tag arm" >> "$P"
    if [[ "$tag" == on ]]; then
      DE=$(docker exec "$CONTAINER_NAME" env 2>/dev/null \
        | grep -c "^TF_GLM_DENSE_EXL3=" || true)
      echo "- the serve env carries TF_GLM_DENSE_EXL3 on ${DE:-0}" \
        "rank container(s)" >> "$P"
      DP=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -icE \
        "dense.exl3|dense_exl3" || true)
      echo "- the dense-exl3 lines in the boot log: ${DP:-0}" \
        "(the pack-open or the fallback warning)" >> "$P"
    fi
    req_file "$OUT/dv-$tag-req.json" "$REF_PROMPT" \
      '{"max_tokens": 1024}'
    chat "$OUT/dv-$tag-req.json" > "$OUT/dv-$tag-greedy.json" || true
    SHA=$(content_sha "$OUT/dv-$tag-greedy.json")
    echo "- the greedy content sha: $SHA" >> "$P"
    WANTED="80cc3802da241e4c8236e943f33f12028608cf706be8a9f"
    WANTED+="0216a89e5a226566d"
    if [ "$SHA" = "$WANTED" ]; then echo "- the witness: IDENTICAL" \
      >> "$P"; else echo "- the witness: MOVED (recorded; the OFF" \
      "arms must agree with each other)" >> "$P"; fi
    # the steady-state decode cell (the v141val shape)
    local bf model S W
    bf=$(mktemp /tmp/dvd.XXXXXX.json)
    python3 -c "
import json, sys
print(json.dumps({'model': sys.argv[1],
  'messages': [{'role': 'user',
                'content': 'Write a 400-word essay about '
                            'lighthouses.'}],
  'max_tokens': 2048, 'temperature': 0, 'seed': 42}))" \
      "$SERVED_NAME" > "$bf"
    model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null) || model=""
    python3 -c "import json,sys
b = json.load(open(sys.argv[1]))
b[\"model\"] = sys.argv[2]
json.dump(b, open(sys.argv[1], \"w\"))" "$bf" "$model"
    S=$(date +%s)
    curl -s -m 300 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H "Content-Type: application/json" \
      --data @"$bf" -o "$OUT/dv-$tag-decode.json" || true
    W=$(( $(date +%s) - S )); rm -f "$bf"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/dv-$tag-decode.json'))
    ct = d['usage']['completion_tokens']
    print('- steady-state decode: %d tokens in %d s'
          ' = %.1f tok/s (wall incl. prefill)'
          % (ct, $W, ct / max($W, 1)))
except Exception as e:
    print('- the decode probe FAILED: ' + repr(e))
" >> "$P"
  }

  echo "## the three arms (order-matched)" >> "$P"
  denseval_arm def1
  denseval_arm on
  denseval_arm def2

  # the §2 gates + hardmode + the needle grid ride the ON arm
  echo "## the section-2 content gates (the ON arm config)" >> "$P"
  run_gates dv DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
    TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 TF_KV_SHARE= \
    PATCHES="$PATCHES_DENSE" TF_GLM_DENSE_EXL3="$DENSE_PACK" \
    || true

  echo "## hardmode (the v3.2.0 frame; the QUALITY bar: >= 94)" >> "$P"
  mkdir -p "$OUT/dv-hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c "
import json, sys
try: print(json.load(sys.stdin)[\"data\"][0][\"id\"])
except Exception: print(\"\")" 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "denseval" --output-dir "$OUT/dv-hm" --parallel 2 \
    --json-file "$OUT/dv-hm/hm.json" > "$OUT/dv-hm/hm.log" 2>&1 \
    || true
  grep -o "\"final_score\": [0-9]*" "$OUT/dv-hm/hm.json" \
    >> "$P" 2>/dev/null || true

  echo "## the needle grid (20/20 must hold — the depth fact)" >> "$P"
  LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  mkdir -p "$OUT/dv-n"
  NRC=0
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    --format openai --tokenizer "$MODEL_ID" \
    --seed 42 --needle --needle-only \
    --parallel 1 --timeout 240 --no-live \
    --label "denseval-needle" --output-dir "$OUT/dv-n" \
    --json-file "$OUT/dv-n/result.json" \
    > "$OUT/dv-n/bench.log" 2>&1 || NRC=$?
  echo "- the needle exit: $NRC" >> "$P"
  python3 -c "
import json
try:
    d = json.load(open('$OUT/dv-n/result.json'))
    n = d.get('needle') or d.get('scores', {})
    print('- the needle:', n.get('retrieved'), '/', n.get('total'),
          '| errors:', n.get('errors'),
          '| incomplete:', n.get('incomplete'))
except Exception as e:
    print('- the needle parse failed:', e)
" >> "$P"

  echo "## the vision suite (the ON arm; 4/4 must hold)" >> "$P"
  mkdir -p "$OUT/denseval-vision"
  if ! prod_running && docker ps --format "{{.Names}}" \
      | grep -q "^$CONTAINER_NAME$"; then
    python3 scripts/vision-suite-probe.py "http://127.0.0.1:$PORT" \
      "$OUT/denseval-vision/vision.json" \
      > "$OUT/denseval-vision/vision.log" 2>&1 || true
    tail -6 "$OUT/denseval-vision/vision.log" >> "$P" \
      2>/dev/null || true
  else
    echo "- SKIP: the ON-arm server is not up (the gates moved it)" \
      >> "$P"
  fi

  echo "- VERDICT: the OFF arms agree at 80cc3802… + the §2 gates" \
    "PASS + hardmode >= 94 + the needle grid intact = the quality" \
    "lever is REAL — the promotion decision fronts the user with" \
    "the decode/TTFT costs priced; hardmode < 94 or the needle" \
    "grid degraded = close WITHOUT promotion; any §2 gate FAIL = KILL" \
    >> "$P"
  touch "$OUT/.denseval.done"
fi


# ---------------------------------------------------------------------------
# phase: hostcacheval (the giant-context resume fix — the (user) ASAP
# priority, round 202 cont. 43)
#
# The complaint (the user, 2026-12-11, confirmed live): sessions at
# 250k+ tokens lose context between turns and re-prefill from zero.
# The mechanism is pinned: the cont-16 flip moved production to the
# copy-out store, whose kept-states budget is the device leftover
# (~0.3 GiB beside the DFlash2 drafter — the serve line: 14.7 GiB left
# vs sharequal's 17.9 without the drafter). A 250k state is ~1.9 GiB
# (7843 bytes/token measured; production's refusal line: "kept nothing
# at 272384 tokens: 2040 MiB passes the 294 MiB budget"). Every giant
# keep refuses; the pool releases between requests.
#
# The candidate: TF_GLM_HOST_CACHE=1 + --prompt-cache-gib 4 — kept
# states in PINNED HOST memory outside the device plan (the desk-verify
# on v1.4.2: snapshots.pages.onHost() -> cuda_native.zig:401;
# placeHost() flips to host placement when the device plan cannot fit
# the cache; the kv-pool tests assert a host cache spends NO device
# slots and NO copied-row budget). The sharequal battery measured the
# funded copy-out resume BEATING the shared-page aggregate at the
# small shape (4.54 s vs 7.41 s); the GIANT shape is the unmeasured
# cell this phase closes.
#
# The arms' distinguishing input is the env pair itself (the
# arm-distinctness duty): arm A stages the standing copy-out config,
# arm B adds PROMPT_CACHE_GIB=4 + TF_GLM_HOST_CACHE=1 — verified in the
# receipt from each arm's container argv + env + the serve line's own
# placement phrasing (not from the config files, which lie through
# forwarding paths). The request inputs are byte-identical across the
# arms (one builder, built once).
#
# The value bar: arm A's turn-2 TTFT (the full re-prefill — the
# complaint as a number) vs arm B's turn-2 TTFT (the kept-state
# resume). The d50/522K column must hold (the cont-16 ruling's bar);
# hardmode >= 94; the greedy witness stays 80cc3802… on BOTH arms
# (a store-mode change must not move the compute bits).
#
# A PROMOTION moves the flag pair into the promoted repo's config
# (PROMPT_CACHE_GIB + TF_GLM_HOST_CACHE exported) — never from this
# phase alone: the flip is the user's on the receipt.
# ---------------------------------------------------------------------------
if want pcs6val && ! phase_done pcs6val; then
  log "=== pcs6val (the kept-states store size: the qualified 4 GiB" \
    "vs 6 GiB funded — the (user) round-207 memory-headroom pick)"
  P="$OUT/51-pcs6val.md"; : > "$P"
  echo "# pcs6val (the kept-states store SIZE A/B: arm A the qualified" \
    "PROMPT_CACHE_GIB=4, arm B PROMPT_CACHE_GIB=6 — both funded" \
    "TF_GLM_HOST_CACHE=1; the value: the turn-2 TTFT value HOLDS at" \
    "6 GiB and the store HOLDS MORE giant states (the 4-state leg:" \
    "two planted conversations resident simultaneously, turn-2 on" \
    "BOTH under ~30 s); the safety: the greedy witness + the §2" \
    "gates riding the arms)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_pcs6val.md" >> "$P"
  echo "- the prior instrument: hostcacheval (the round-141 shape) —" \
    "the same planted conversation builder and the turn-2 value" \
    "pair; the delta is the store SIZE and the 4-state leg" >> "$P"
  # ---- the value conversation: ONE builder, byte-identical files for
  # both arms (the configs are the delta). The planted token sits at
  # ~50% depth; the engine's own usage.prompt_tokens is the size
  # witness (the phase refuses an arm whose turn-1 prompt is < 200k —
  # the size measured by the engine's observable, not assumed).
  hc_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000  # calibrated on the v1.4.2 tokenizer: 62_500 words
             # measured 123_890 tokens (~1.98 tokens/word) —
             # 126_000 words ≈ 249.7k tokens
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                 for i, w in ((i, words[i % len(words)])
                              for i in range(n)))
fill = fill[: len(fill) // 2] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[len(fill) // 2:]
turn1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
         "messages": [{"role": "user", "content":
                       fill + "\n\nReply with just the warehouse "
                       "ID from the manifest above."}]}
json.dump(turn1, open(f"{out}/hc-turn1.json", "w"))
PYEOF
  }
  hc_conv
  hc_turn2() {  # $1 dest, $2 turn-1 reply content — the growing history
    HC_REPLY="$2" python3 - "$1" "$OUT" <<'PYEOF'
import json, os, sys
t1 = json.load(open(f"{sys.argv[2]}/hc-turn1.json"))
msgs = list(t1["messages"])
msgs.append({"role": "assistant", "content": os.environ["HC_REPLY"]})
msgs.append({"role": "user", "content": "What warehouse did the "
             "manifest above carry? Reply with just the ID."})
json.dump({"model": t1["model"], "temperature": t1["temperature"],
           "max_tokens": t1["max_tokens"], "messages": msgs},
          open(sys.argv[1], "w"))
PYEOF
  }
  # ---- the arm runner: $1 label
  hc_arm() {
    local arm="$1" HCENV=() T1 T2 S TOKENS MODEL
    # BOTH arms funded (the round-141 verdict retired the unfunded
    # arm); the SIZE is the delta: A the qualified 4, B the candidate 6.
    local pcs_gib=4; [ "$arm" = b ] && pcs_gib=6
    HCENV=(TF_GLM_HOST_CACHE=1 PROMPT_CACHE_GIB="$pcs_gib")
    echo "## arm $arm (load + the value pair)" >> "$P"
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_KV_SHARE= "${HCENV[@]}"; then
      echo "- load $(( $(date +%s) - S )) s" >> "$P"
      echo "- the serve line: $(serve_line)" >> "$P"
    else
      echo "- REFUSED (the prepare/start log tail):" >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "pcs6val: the arm-$arm serve refused"
    fi
    # the arm-distinctness duty: the arms' distinguishing input is the
    # store SIZE (--prompt-cache-gib 4 vs 6; both funded) — verified in
    # the rank-0 container's ARGV, not the config file.
    # The argv parses the container's Cmd AS A JSON ARRAY (the round-202-
    # cont-44 lesson: tr/grep on the printed slice carries the ']' into
    # the value token — '4]' != '4' — and died a clean serve).
    local E0 A0
    E0=$(docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | { grep -c "TF_GLM_HOST_CACHE=1" || true; })
    A0=$(docker inspect "$CONTAINER_NAME" \
      --format "{{json .Config.Cmd}}" | python3 -c "
import json, sys
cmd = json.load(sys.stdin)
flags = dict(zip(cmd, cmd[1:]))
print(flags.get('--prompt-cache-gib', 'ABSENT'))" \
      2>/dev/null) || A0=PARSE-FAILED
    echo "- the arm-$arm env witnesses: TF_GLM_HOST_CACHE=1 on rank-0" \
      "$E0; the argv --prompt-cache-gib value: '${A0:-absent}'" >> "$P"
    # both arms funded; the SIZE is the arm-distinctness witness
    [ "$E0" == 1 ] || die \
      "pcs6val: arm $arm ran WITHOUT TF_GLM_HOST_CACHE=1"
    if [ "$arm" = b ]; then
      [ "$A0" == 6 ] || die \
        "pcs6val: arm B ran WITHOUT --prompt-cache-gib 6"
    else
      [ "$A0" == 4 ] || die \
        "pcs6val: arm A ran WITHOUT --prompt-cache-gib 4"
    fi
    # turn 1 (cold): the full prefill — the model id patched from the
    # live serve (sharequal's pattern)
    MODEL=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c "
import json, sys
try: print(json.load(sys.stdin)['data'][0]['id'])
except Exception: print('')" 2>/dev/null) || MODEL=""
    [ -n "$MODEL" ] || die "pcs6val: arm $arm could not read the model id"
    python3 -c "import json,sys
b = json.load(open(sys.argv[1])); b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$OUT/hc-turn1.json" "$MODEL"
    T1=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$OUT/hc-turn1.json" -o "$OUT/hc-$arm-t1.json" \
      -w "%{time_starttransfer}" 2>/dev/null || echo 0)
    TOKENS=$(python3 -c "
import json
try:
    d = json.load(open('$OUT/hc-$arm-t1.json'))
    print(d.get('usage', {}).get('prompt_tokens', 0))
except Exception:
    print(0)")
    echo "- turn 1 (cold): ttft_wall ${T1}s; the engine's own" \
      "prompt_tokens: $TOKENS" >> "$P"
    [ "$TOKENS" -ge 200000 ] || die "pcs6val: arm $arm's turn-1" \
      "prompt is ${TOKENS} tokens (< 200k — the value cell is void)"
    # turn 2: the same history + the resume question; the TTFT is the
    # value number; the answer must still name the token
    python3 -c "
import json, sys
d = json.load(open('$OUT/hc-$arm-t1.json'))
print(d['choices'][0]['message'].get('content') or '')" \
      > "$OUT/hc-$arm-reply.txt"
    hc_turn2 "$OUT/hc-$arm-t2.json" "$(cat "$OUT/hc-$arm-reply.txt")"
    T2=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$OUT/hc-$arm-t2.json" -o "$OUT/hc-$arm-t2-out.json" \
      -w "%{time_starttransfer}" 2>/dev/null || echo 0)
    printf '%s' "$T2" > "$OUT/hc-$arm-t2.wall"
    echo "- turn 2: ttft_wall ${T2}s <- THE VALUE NUMBER" >> "$P"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/hc-$arm-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:60]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
    # the greedy same-bits witness
    req_file "$OUT/hc-$arm-greedy-req.json" "$REF_PROMPT" \
      '{"max_tokens": 1024}'
    chat "$OUT/hc-$arm-greedy-req.json" \
      > "$OUT/hc-$arm-greedy.json" || true
    echo "- the greedy content sha: $(content_sha \
      "$OUT/hc-$arm-greedy.json") (the standing: 80cc3802da241e…)" >> "$P"
    # the engine's own keep/resume lines for the two turns
    echo "- the engine's cache lines (kept / refused / hits /" \
      "resumed-at — the mechanism witness):" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | grep -iE "prompt cache|kept nothing|refused" | tail -8 \
      | cut -c1-170 | sed 's/^/  /' >> "$P" || true
  }
  # ---- arm A: the standing copy-out (the complaint as a number)
  hc_arm a
  # ---- arm B: the funded host store (the candidate)
  hc_arm b
  # ---- the value verdict
  echo "## the value verdict" >> "$P"
  python3 -c "
import json
try:
    a = open('$OUT/hc-a-t2.wall').read().strip()
    b = open('$OUT/hc-b-t2.wall').read().strip()
    fa, fb = float(a), float(b)
    print('- arm A turn-2 ttft_wall: %s s; arm B: %s s; delta: %.1f s'
          % (a, b, fa - fb))
    print('- arm B resume speedup: %.1fx' % (fa / fb) if fb > 0
          else '- arm B ttft 0: the value cell failed')
except Exception as e:
    print('- the value verdict parse failed:', e)
print('- the verdict bar: arm B must also keep the context'
      ' (74213) and hold the greedy witness')" >> "$P" \
    2>&1 || true
  # ---- THE 4-STATE LEG (the store-size value: the extra 2 GiB holds
  # more giant states RESIDENT SIMULTANEOUSLY). Arm B's serve is up
  # (PROMPT_CACHE_GIB=6). Arm B's value pair already put ONE giant
  # state in the store; now plant a SECOND distinct giant conversation
  # (a different manifest id), turn-2 it, and require BOTH resumes:
  # the second's turn-2 must hit (its state kept) — the engine's own
  # cache lines are the witness for how many giant states sit resident
  # inside the 6 GiB store. The state-size constant ~7843 bytes/token
  # (the hostcacheval desk-verify): a ~250k-token state is ~1.9 GiB,
  # so 6 GiB holds ~3 plus the pool's borrowed pages; the leg proves
  # the SECOND state survives beside the first.
  echo "## the 4-state leg (the second giant conversation resident" \
    "beside the first; its turn-2 resume hits)" >> "$P"
  pcs_state2() {
    python3 - "$OUT" <<'PCS2PY'
import json, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                 for i, w in ((i, words[i % len(words)])
                              for i in range(n)))
fill = fill[: len(fill) // 2] + \
    " Somewhere above, a manifest reads GRANARY-31899. " + \
    fill[len(fill) // 2:]
turn1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
         "messages": [{"role": "user", "content":
                       fill + "\n\nReply with just the granary "
                       "ID from the manifest above."}]}
json.dump(turn1, open(f"{out}/hc2-turn1.json", "w"))
PCS2PY
  }
  pcs_state2
  # state 2, turn 1 (the cold fill: it COEXISTS or EVICTS — the
  # engine's cache lines are the witness, never assumed)
  S2=$(date +%s)
  R2=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H "Content-Type: application/json" --data @"$OUT/hc2-turn1.json") \
    || R2=""
  W2=$(printf '%s' "$R2" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    print(d['choices'][0]['message'].get('content') or '')
except Exception:
    print('')" 2>/dev/null)
  echo "- state-2 turn 1: $(( $(date +%s) - S2 )) s; reply len" \
    "${#W2}; carries granary: $(printf '%s' "$W2" | grep -c 31899 || true)" \
    >> "$P"
  # state 2, turn 2 (the resume under test)
  HC_REPLY="$W2" python3 - "$OUT/hc2-turn2.json" "$OUT" <<'PCS2PYB'
import json, os, sys
t1 = json.load(open(f"{sys.argv[2]}/hc2-turn1.json"))
msgs = list(t1["messages"])
msgs.append({"role": "assistant", "content": os.environ["HC_REPLY"]})
msgs.append({"role": "user", "content": "What granary did the "
             "manifest above carry? Reply with just the ID."})
json.dump({"model": t1["model"], "temperature": t1["temperature"],
           "max_tokens": t1["max_tokens"], "messages": msgs},
          open(sys.argv[1], "w"))
PCS2PYB
  S2=$(date +%s)
  C2=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
    -H "Content-Type: application/json" --data @"$OUT/hc2-turn2.json") \
    || C2=""
  W2b=$(printf '%s' "$C2" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    print(d['choices'][0]['message'].get('content') or '')
except Exception:
    print('')" 2>/dev/null)
  W2T=$(($(date +%s) - S2))
  echo "$W2T" > "$OUT/hc2-t2.wall"
  echo "- state-2 turn-2 ttft_wall: ${W2T}s (the resume under test;" \
    "< ~30 s = the store held BOTH giant states)" >> "$P"
  echo "- state-2 turn-2 answer carries 31899:" \
    "$(printf '%s' "$W2b" | grep -c 31899 || true)" >> "$P"
  echo "- the engine's cache lines during the leg (kept/resumed/" \
    "evicted — the mechanism witness):" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 \
    | grep -iE "prompt cache|kept|evict|resumed" | tail -10 \
    | cut -c1-170 | sed 's/^/  /' >> "$P" || true

  # ---- the safety gates on arm B's serve (the cont-16 bar)
  echo "## the safety gates (the arm-B serve; the cont-16 bar)" >> "$P"
  echo "### hardmode (the QUALITY bar: >= 94)" >> "$P"
  mkdir -p "$OUT/hc-hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c "
import json, sys
try: print(json.load(sys.stdin)['data'][0]['id'])
except Exception: print('')" 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "pcs6val" --output-dir "$OUT/hc-hm" --parallel 2 \
    --json-file "$OUT/hc-hm/hm.json" > "$OUT/hc-hm/hm.log" 2>&1 \
    || true
  grep -o "\"final_score\": [0-9]*" "$OUT/hc-hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "### the needle (the d50/522K column must hold; the 348K" \
    "gate 15/15)" >> "$P"
  LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  echo "- the engine log line position at the start: $LOGPOS" >> "$P"
  mkdir -p "$OUT/hc-n"
  NRC=0
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    --format openai --tokenizer "$MODEL_ID" \
    --seed 42 --needle --needle-only \
    --parallel 1 --timeout 240 --no-live \
    --label "pcs6val-needle" --output-dir "$OUT/hc-n" \
    --json-file "$OUT/hc-n/result.json" \
    > "$OUT/hc-n/bench.log" 2>&1 || NRC=$?
  echo "- the needle exit: $NRC" >> "$P"
  # the needle receipt: --json-file writes no result.json on --needle-only
  # (the denseval receipt's lesson); the dated .md under hc-n carries the
  # grid — parse it as the fallback
  NMD=$(find "$OUT/hc-n" -name '*needle.md' -type f 2>/dev/null \
    | sort | tail -1)
  python3 - "$NMD" <<'PYNEEDLE' >> "$P" 2>&1 || true
import json, re, sys
grid = None
try:
    d = json.load(open('$OUT/hc-n/result.json'))
    n = d.get('needle') or d.get('scores', {})
    print('- the needle:', n.get('retrieved'), '/', n.get('total'),
          '| errors:', n.get('errors'),
          '| incomplete:', n.get('incomplete'))
except Exception:
    pass
try:
    md = open(sys.argv[1]).read()
    rows = re.findall(r'\| ~([0-9,]+) \| ([0-9.]+)% \|', md)
    grid = ', '.join(f'{c}: {p}%' for c, p in rows)
    print('- the needle grid by depth:', grid or 'PARSE-EMPTY')
    miss = re.search(r'Missed Needles \((\d+) total\)', md)
    print('- the missed-needle count:', miss.group(1)
          if miss else '0 (none listed)')
except Exception as e:
    print('- the needle-grid fallback parse failed:', e)
PYNEEDLE
  echo "## the engine's lines during the needle cells" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 | tail -n +"$((LOGPOS + 1))" \
    | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
    | grep -iE "error|warning|kv pool|prompt cache|illegal" | head -20 \
    | cut -c1-190 | sed 's/^/  /' >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 | tail -n +"$((LOGPOS + 1))" \
    > "$OUT/hc-n-engine.log"
  echo "- VERDICT: the fix QUALIFIES if arm B's engine lines show the" \
    "giant state KEPT and the turn-2 resume served from it" \
    "(resumed-at far past 0 — the mechanism witness; arm A's window" \
    "serve may ALSO resume: its store budget is boot-host-free-" \
    "dependent (2604 MiB observed) unlike production's 294 MiB," \
    "so the VALUE number is arm B's turn-2 TTFT against" \
    "production's full re-prefill (~161 s measured on arm A turn 1)," \
    "not against arm A's own turn-2), arm B's turn-2 answer still" \
    "carries 74213, the greedy witness holds on BOTH arms," \
    "hardmode >= 94, and the needle's d50/522K column holds —" \
    "the production flip is the user's on this receipt; any" \
    "§-safety miss KILLS the fix path (the cont-16 ruling stands)" \
    >> "$P"
  touch "$OUT/.pcs6val.done"
fi


if want hostcacheval && ! phase_done hostcacheval; then
  log "=== hostcacheval (the giant-context resume: the standing" \
    "copy-out vs the funded host store — the user's ASAP priority)"
  P="$OUT/50-hostcacheval.md"; : > "$P"
  echo "# hostcacheval (the giant-context resume: arm A the standing" \
    "copy-out, arm B the funded host store TF_GLM_HOST_CACHE=1 +" \
    "PROMPT_CACHE_GIB=4; the value: a ~250k conversation's turn-2" \
    "TTFT; the safety: the greedy witness + hardmode + the d50/522K" \
    "column)" >> "$P"
  echo "- the brief: docs/STAGE_BRIEF_hostcacheval.md" >> "$P"
  echo "- the desk-verify: onHost/placeHost/hostCacheBytes read on" \
    "v1.4.2 (the brief carries the line numbers); the state-size" \
    "constant 7843 bytes/token measured; production's refusal line" \
    "quoted (2040 MiB vs the 294 MiB budget)" >> "$P"
  # ---- the value conversation: ONE builder, byte-identical files for
  # both arms (the configs are the delta). The planted token sits at
  # ~50% depth; the engine's own usage.prompt_tokens is the size
  # witness (the phase refuses an arm whose turn-1 prompt is < 200k —
  # the size measured by the engine's observable, not assumed).
  hc_conv() {
    python3 - "$OUT" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
words = ("harbor lantern gravel meadow tideline quarry bramble "
         "inkwell thicket ferry cistern gable linden sluice cobble "
         "rafter minnow heather bracken cellars windlass tarn larch "
         "furrow beck gantry lintel osier marl culvert").split()
n = 126_000  # calibrated on the v1.4.2 tokenizer: 62_500 words
             # measured 123_890 tokens (~1.98 tokens/word) —
             # 126_000 words ≈ 249.7k tokens
fill = " ".join(w if i % 11 else f"{w}-{i % 97}"
                 for i, w in ((i, words[i % len(words)])
                              for i in range(n)))
fill = fill[: len(fill) // 2] + \
    " Somewhere above, a manifest reads WAREHOUSE-74213. " + \
    fill[len(fill) // 2:]
turn1 = {"model": "XMODELX", "temperature": 0, "max_tokens": 2048,
         "messages": [{"role": "user", "content":
                       fill + "\n\nReply with just the warehouse "
                       "ID from the manifest above."}]}
json.dump(turn1, open(f"{out}/hc-turn1.json", "w"))
PYEOF
  }
  hc_conv
  hc_turn2() {  # $1 dest, $2 turn-1 reply content — the growing history
    HC_REPLY="$2" python3 - "$1" "$OUT" <<'PYEOF'
import json, os, sys
t1 = json.load(open(f"{sys.argv[2]}/hc-turn1.json"))
msgs = list(t1["messages"])
msgs.append({"role": "assistant", "content": os.environ["HC_REPLY"]})
msgs.append({"role": "user", "content": "What warehouse did the "
             "manifest above carry? Reply with just the ID."})
json.dump({"model": t1["model"], "temperature": t1["temperature"],
           "max_tokens": t1["max_tokens"], "messages": msgs},
          open(sys.argv[1], "w"))
PYEOF
  }
  # ---- the arm runner: $1 label
  hc_arm() {
    local arm="$1" HCENV=() T1 T2 S TOKENS MODEL
    if [ "$arm" = b ]; then
      HCENV=(PROMPT_CACHE_GIB=4 TF_GLM_HOST_CACHE=1)
    fi
    echo "## arm $arm (load + the value pair)" >> "$P"
    S=$(date +%s)
    if restart DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 \
        PARALLEL=4 TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0 \
        TF_KV_SHARE= "${HCENV[@]}"; then
      echo "- load $(( $(date +%s) - S )) s" >> "$P"
      echo "- the serve line: $(serve_line)" >> "$P"
    else
      echo "- REFUSED (the prepare/start log tail):" >> "$P"
      tail -6 "$LOG" | sed 's/^/  /' >> "$P"
      die "hostcacheval: the arm-$arm serve refused"
    fi
    # the env/argv witnesses (the arm-distinctness duty: the PAIR must
    # reach the rank-0 container; the env check, not the config file).
    # The argv parses the container's Cmd AS A JSON ARRAY (the round-202-
    # cont-44 lesson: tr/grep on the printed slice carries the ']' into
    # the value token — '4]' != '4' — and died a clean serve).
    local E0 A0
    E0=$(docker inspect "$CONTAINER_NAME" \
      --format "{{range .Config.Env}}{{println .}}{{end}}" \
      | { grep -c "TF_GLM_HOST_CACHE=1" || true; })
    A0=$(docker inspect "$CONTAINER_NAME" \
      --format "{{json .Config.Cmd}}" | python3 -c "
import json, sys
cmd = json.load(sys.stdin)
flags = dict(zip(cmd, cmd[1:]))
print(flags.get('--prompt-cache-gib', 'ABSENT'))" \
      2>/dev/null) || A0=PARSE-FAILED
    echo "- the arm-$arm env witnesses: TF_GLM_HOST_CACHE=1 on rank-0" \
      "$E0; the argv --prompt-cache-gib value: '${A0:-absent}'" >> "$P"
    if [ "$arm" = b ]; then
      [ "$E0" == 1 ] || die \
        "hostcacheval: arm B ran WITHOUT TF_GLM_HOST_CACHE=1"
      [ "$A0" == 4 ] || die \
        "hostcacheval: arm B ran WITHOUT --prompt-cache-gib 4"
    else
      [ "$E0" == 0 ] || die \
        "hostcacheval: arm A carried the host-cache env (an A/A)"
      [ "$A0" != 4 ] || die \
        "hostcacheval: arm A carried the flag (an A/A)"
    fi
    # turn 1 (cold): the full prefill — the model id patched from the
    # live serve (sharequal's pattern)
    MODEL=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
      | python3 -c "
import json, sys
try: print(json.load(sys.stdin)['data'][0]['id'])
except Exception: print('')" 2>/dev/null) || MODEL=""
    [ -n "$MODEL" ] || die "hostcacheval: arm $arm could not read the model id"
    python3 -c "import json,sys
b = json.load(open(sys.argv[1])); b['model'] = sys.argv[2]
json.dump(b, open(sys.argv[1], 'w'))" "$OUT/hc-turn1.json" "$MODEL"
    T1=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$OUT/hc-turn1.json" -o "$OUT/hc-$arm-t1.json" \
      -w "%{time_starttransfer}" 2>/dev/null || echo 0)
    TOKENS=$(python3 -c "
import json
try:
    d = json.load(open('$OUT/hc-$arm-t1.json'))
    print(d.get('usage', {}).get('prompt_tokens', 0))
except Exception:
    print(0)")
    echo "- turn 1 (cold): ttft_wall ${T1}s; the engine's own" \
      "prompt_tokens: $TOKENS" >> "$P"
    [ "$TOKENS" -ge 200000 ] || die "hostcacheval: arm $arm's turn-1" \
      "prompt is ${TOKENS} tokens (< 200k — the value cell is void)"
    # turn 2: the same history + the resume question; the TTFT is the
    # value number; the answer must still name the token
    python3 -c "
import json, sys
d = json.load(open('$OUT/hc-$arm-t1.json'))
print(d['choices'][0]['message'].get('content') or '')" \
      > "$OUT/hc-$arm-reply.txt"
    hc_turn2 "$OUT/hc-$arm-t2.json" "$(cat "$OUT/hc-$arm-reply.txt")"
    T2=$(curl -s -m 900 "http://127.0.0.1:$PORT/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      --data @"$OUT/hc-$arm-t2.json" -o "$OUT/hc-$arm-t2-out.json" \
      -w "%{time_starttransfer}" 2>/dev/null || echo 0)
    printf '%s' "$T2" > "$OUT/hc-$arm-t2.wall"
    echo "- turn 2: ttft_wall ${T2}s <- THE VALUE NUMBER" >> "$P"
    python3 -c "
import json
try:
    d = json.load(open('$OUT/hc-$arm-t2-out.json'))
    c = d['choices'][0]['message'].get('content') or ''
    hit = '74213' in c.replace(' ', '')
    print('- turn 2 kept the context:', hit,
          '(answer:', repr(c[:60]), ')')
except Exception as e:
    print('- the turn-2 parse failed:', e)" >> "$P"
    # the greedy same-bits witness
    req_file "$OUT/hc-$arm-greedy-req.json" "$REF_PROMPT" \
      '{"max_tokens": 1024}'
    chat "$OUT/hc-$arm-greedy-req.json" \
      > "$OUT/hc-$arm-greedy.json" || true
    echo "- the greedy content sha: $(content_sha \
      "$OUT/hc-$arm-greedy.json") (the standing: 80cc3802da241e…)" >> "$P"
    # the engine's own keep/resume lines for the two turns
    echo "- the engine's cache lines (kept / refused / hits /" \
      "resumed-at — the mechanism witness):" >> "$P"
    docker logs "$CONTAINER_NAME" 2>&1 \
      | grep -iE "prompt cache|kept nothing|refused" | tail -8 \
      | cut -c1-170 | sed 's/^/  /' >> "$P" || true
  }
  # ---- arm A: the standing copy-out (the complaint as a number)
  hc_arm a
  # ---- arm B: the funded host store (the candidate)
  hc_arm b
  # ---- the value verdict
  echo "## the value verdict" >> "$P"
  python3 -c "
import json
try:
    a = open('$OUT/hc-a-t2.wall').read().strip()
    b = open('$OUT/hc-b-t2.wall').read().strip()
    fa, fb = float(a), float(b)
    print('- arm A turn-2 ttft_wall: %s s; arm B: %s s; delta: %.1f s'
          % (a, b, fa - fb))
    print('- arm B resume speedup: %.1fx' % (fa / fb) if fb > 0
          else '- arm B ttft 0: the value cell failed')
except Exception as e:
    print('- the value verdict parse failed:', e)
print('- the verdict bar: arm B must also keep the context'
      ' (74213) and hold the greedy witness')" >> "$P" \
    2>&1 || true
  # ---- the safety gates on arm B's serve (the cont-16 bar)
  echo "## the safety gates (the arm-B serve; the cont-16 bar)" >> "$P"
  echo "### hardmode (the QUALITY bar: >= 94)" >> "$P"
  mkdir -p "$OUT/hc-hm"
  model=$(curl -s -m 10 "http://127.0.0.1:$PORT/v1/models" \
    | python3 -c "
import json, sys
try: print(json.load(sys.stdin)['data'][0]['id'])
except Exception: print('')" 2>/dev/null) || model=""
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT" --model "$model" \
    --format openai --tokenizer "$MODEL_ID" --hardmode \
    --label "hostcacheval" --output-dir "$OUT/hc-hm" --parallel 2 \
    --json-file "$OUT/hc-hm/hm.json" > "$OUT/hc-hm/hm.log" 2>&1 \
    || true
  grep -o "\"final_score\": [0-9]*" "$OUT/hc-hm/hm.json" \
    >> "$P" 2>/dev/null || true
  echo "### the needle (the d50/522K column must hold; the 348K" \
    "gate 15/15)" >> "$P"
  LOGPOS=$(docker logs "$CONTAINER_NAME" 2>&1 | wc -l)
  echo "- the engine log line position at the start: $LOGPOS" >> "$P"
  mkdir -p "$OUT/hc-n"
  NRC=0
  PYTHONUNBUFFERED=1 "$BENCH" run \
    ${TF_BENCH_KEY:+--api-key "$TF_BENCH_KEY"} \
    --base-url "http://127.0.0.1:$PORT/v1" \
    --model "$SERVED_NAME" \
    --format openai --tokenizer "$MODEL_ID" \
    --seed 42 --needle --needle-only \
    --parallel 1 --timeout 240 --no-live \
    --label "hostcacheval-needle" --output-dir "$OUT/hc-n" \
    --json-file "$OUT/hc-n/result.json" \
    > "$OUT/hc-n/bench.log" 2>&1 || NRC=$?
  echo "- the needle exit: $NRC" >> "$P"
  # the needle receipt: --json-file writes no result.json on --needle-only
  # (the denseval receipt's lesson); the dated .md under hc-n carries the
  # grid — parse it as the fallback
  NMD=$(find "$OUT/hc-n" -name '*needle.md' -type f 2>/dev/null \
    | sort | tail -1)
  python3 - "$NMD" <<'PYNEEDLE' >> "$P" 2>&1 || true
import json, re, sys
grid = None
try:
    d = json.load(open('$OUT/hc-n/result.json'))
    n = d.get('needle') or d.get('scores', {})
    print('- the needle:', n.get('retrieved'), '/', n.get('total'),
          '| errors:', n.get('errors'),
          '| incomplete:', n.get('incomplete'))
except Exception:
    pass
try:
    md = open(sys.argv[1]).read()
    rows = re.findall(r'\| ~([0-9,]+) \| ([0-9.]+)% \|', md)
    grid = ', '.join(f'{c}: {p}%' for c, p in rows)
    print('- the needle grid by depth:', grid or 'PARSE-EMPTY')
    miss = re.search(r'Missed Needles \((\d+) total\)', md)
    print('- the missed-needle count:', miss.group(1)
          if miss else '0 (none listed)')
except Exception as e:
    print('- the needle-grid fallback parse failed:', e)
PYNEEDLE
  echo "## the engine's lines during the needle cells" >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 | tail -n +"$((LOGPOS + 1))" \
    | grep -viE "GET /metrics|POST /v1/chat|GET /health|GET /v1/models" \
    | grep -iE "error|warning|kv pool|prompt cache|illegal" | head -20 \
    | cut -c1-190 | sed 's/^/  /' >> "$P"
  docker logs "$CONTAINER_NAME" 2>&1 | tail -n +"$((LOGPOS + 1))" \
    > "$OUT/hc-n-engine.log"
  echo "- VERDICT: the fix QUALIFIES if arm B's engine lines show the" \
    "giant state KEPT and the turn-2 resume served from it" \
    "(resumed-at far past 0 — the mechanism witness; arm A's window" \
    "serve may ALSO resume: its store budget is boot-host-free-" \
    "dependent (2604 MiB observed) unlike production's 294 MiB," \
    "so the VALUE number is arm B's turn-2 TTFT against" \
    "production's full re-prefill (~161 s measured on arm A turn 1)," \
    "not against arm A's own turn-2), arm B's turn-2 answer still" \
    "carries 74213, the greedy witness holds on BOTH arms," \
    "hardmode >= 94, and the needle's d50/522K column holds —" \
    "the production flip is the user's on this receipt; any" \
    "§-safety miss KILLS the fix path (the cont-16 ruling stands)" \
    >> "$P"
  touch "$OUT/.hostcacheval.done"
fi


if want summary; then
  log "=== summary"
  S="$OUT/CAMPAIGN.md"
  {
    echo "# Replication campaign $RUN_ID"
    echo
    echo "## Gates"
    grep -hE \
      "^- (PASS|FAIL|NOTE|depth|batch|usage|server|RoCE|PARALLEL|.*refused)" \
      "$OUT"/[0-9]*.md 2>/dev/null | head -60 || true
    echo
    echo "## Phase receipts"
    for f in "$OUT"/[0-9]*.md; do [ -f "$f" ] || continue; echo \
      "### $(basename "$f")"; cat "$f"; echo; done
    echo "## Way forward"
    echo "- Content-form gates (VALIDATION §2 receipt, 2026-10-23): PASS =" \
      "content-identical;"
    echo "  raw-byte differences are the engine's documented" \
      "nondeterminism, not a cache fault."
    echo "- dense4fp8 vs parity: tool-eval 92 = 92 (first campaign); this" \
      "campaign's"
    echo "  throughput + climb receipts pick the serving config and its stream count."
    echo "- kvqual4 PASS + throughput lead = dense4fp8 is the qualified ladder config;"
    echo "  feed the cliff/prefill receipts into the next upstream note."
  } > "$S"
  if ./scripts/render-perf-chart.sh --check >> "$S" 2>&1; then
    log "chart check: the committed SVG matches the anchors"
  else
    log "chart check: STALE vs the anchors — regenerate and commit" \
      "(render-perf-chart.sh)"
  fi
  log "campaign complete: $S"
  tail -40 "$S"
fi
log "done."
