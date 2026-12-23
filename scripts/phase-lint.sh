#!/usr/bin/env bash
# scripts/phase-lint.sh — the mechanical pre-launch catch for the two staging
# failure classes that burned windows 33 and 34 (round 140):
#   (a) unguarded grep at a pipeline's end inside a command substitution or a
#       run-qualification phase block: under `set -euo pipefail`, a no-match
#       grep exits 1 and set -e kills the whole window (window 34);
#   (b) K=V env pairs staged by hand whose name the consumer never reads —
#       start.sh's flags are the contract (window 33: PROMPT_PROMPT_CACHE_GIB).
# Usage: phase-lint.sh [run-qualification.sh] — exits nonzero on findings.
# Wired into autonomous-launch.sh BEFORE a window starts; the launch REFUSES
# on findings (a lint failure is cheaper than a dead window).
set -uo pipefail
cd "$(dirname "$0")/.."
TARGET="${1:-scripts/run-qualification.sh}"
fails=0
say() { printf '%s\n' "$*"; }

say "== phase-lint: $TARGET =="

# (a) unguarded greps in ASSIGNMENT command substitutions: `VAR=$( ... | grep
# ... )`
# where the substitution's last command is a grep (incl. `grep -c`, which exits
# 1
# on a zero count). An assignment's status IS the substitution's, so set -e
# kills
# the script (window 34). Echo-embedded substitutions are status-discarded and
# are NOT flagged (empirically safe across every window; e.g. the serve-line
# echoes). Parsing is paren-depth-aware and quote-aware so a grep pattern
# containing escaped parens does not truncate the body.
lint_unguarded() {
  python3 - "$TARGET" <<'PYL'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
finds = []
for i, line in enumerate(src.splitlines(), 1):
    # find $( ... ) spans with paren-depth counting, honoring quotes
    j = 0
    while True:
        k = line.find("$(", j)
        if k < 0:
            break
        depth, m = 1, k + 2
        quote = None
        while m < len(line) and depth:
            ch = line[m]
            if quote:
                if ch == quote:
                    quote = None
            elif ch in "\"'":
                quote = ch
            elif ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            m += 1
        if depth == 0:
            body = line[k + 2:m - 1]
            # only assignment-shaped substitutions carry the status
            prefix = line[:k].rstrip()
            if re.search(r'=\s*$', prefix) or re.search(r'\b(local|readonly)\s+\S+\s*=\s*$', prefix):
                tail = body.rstrip()
                # last command is grep (any flags)? tokenize on unquoted pipes
                pipes = []
                q = None
                for n, ch in enumerate(tail):
                    if q:
                        if ch == q: q = None
                    elif ch in "\"'": q = ch
                    elif ch == "|": pipes.append(n)
                last_cmd = tail[pipes[-1] + 1:].strip() if pipes else tail
                if re.match(r'grep(\s|$)', last_cmd) and "|| true" not in body:
                    finds.append((i, line.strip()[:150]))
            j = m
        else:
            j = k + 2
for i, l in finds:
    print(f"FIND (unguarded grep tailing an assignment substitution) line {i}: {l}")
sys.exit(0)
PYL
}
lint_out=$(lint_unguarded)
lint_rc=0
if [ -n "$lint_out" ]; then
  say "$lint_out"; fails=$((fails + 1)); lint_rc=1
else
  say "PASS: no unguarded greps in command substitutions"
fi

# (b) env names staged by phase code against the consumers' contract:
# only lines that PASS K=V pairs to the restart/restart_fb/run_gates helpers
# matter — those go through `env` to start.sh. Ordinary shell assignments
# (TS=, V1CONV=, ...) are local and are NOT checked.
lint_envnames() {
  python3 - "$TARGET" <<'PYL'
import re, sys
target, = sys.argv[1:]
known = set()
for f in ("scripts/start.sh", "config.sh"):
    src = open(f, encoding="utf-8").read()
    known |= set(re.findall(r'^\s*(?:export\s+)?([A-Z][A-Z0-9_]+)=', src, re.M))
    known |= set(re.findall(r'\[\[ -z "\$\{?([A-Z][A-Z0-9_]+)\}?" \]\]', src))
allow = {"DENSE_BITS", "HEAD_BITS", "KV_CACHE", "CONTEXT", "PARALLEL", "PATCHES",
         "PORT", "DRAFTS", "VISION", "CHAT_TEMPLATE", "PROMPT_CACHE_GIB",
         "SPILL_GIB", "TF_KV_SHARE", "TF_PROMPT_CACHE_FIRST"}
bad = []
for i, line in enumerate(open(target, encoding="utf-8"), 1):
    if not re.search(r'\b(restart|restart_fb|run_gates)\s', line):
        continue
    for m in re.finditer(r'\b([A-Z][A-Z0-9_]+)=', line):
        name = m.group(1)
        if name in known or name in allow or name.startswith("TF_") or name.startswith("NCCL_"):
            continue
        bad.append((name, i, line.strip()[:130]))
for name, i, l in bad:
    print(f"FIND (env pair on a restart/gates line not in start.sh/config.sh's contract) line {i}: {name} — {l}")
sys.exit(0)
PYL
}
lint_envout=$(lint_envnames)
if [ -n "$lint_envout" ]; then
  say "$lint_envout"; fails=$((fails + 1))
else
  say "PASS: every staged K=V name is in the consumers' contract"
fi

# (c) `local` outside a function body: a RUNTIME error bash -n cannot see —
# the window-37 void (the round-150 drop020val phase staged `local
# D020_PATCHES=...` at top level; the phase died in 10 s, rc=1, before the
# first prepare). Scan for `local` lines and flag any whose enclosing block
# is not a function definition.
lint_locals() {
  python3 - "$TARGET" <<'PYL'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
lines = src.split("\n")
# function-definition start lines: `name() {` (incl. `function name() {`)
func_starts = set()
for i, ln in enumerate(lines, 1):
    if re.match(r'^\s*(function\s+)?[A-Za-z_][A-Za-z0-9_]*\s*\(\)\s*\{', ln):
        func_starts.add(i)
# walk brace depth; a `local` whose line is not inside any function body flags
depth = 0
start_stack = []          # depths at which a function body began
cur_func_depth = None
for i, ln in enumerate(lines, 1):
    if i in func_starts and cur_func_depth is None:
        cur_func_depth = depth
    depth += ln.count("{") - ln.count("}")
    # leaving the function body when depth drops back to its start
    if cur_func_depth is not None \
            and depth <= cur_func_depth \
            and i not in func_starts:
        cur_func_depth = None
    stripped = ln.strip()
    if re.match(r'^local\b', stripped) and cur_func_depth is None:
        print(f"FIND (local outside a function body — a runtime error) "
              f"line {i}: {stripped[:120]}")
sys.exit(0)
PYL
}
lint_locout=$(lint_locals)
if [ -n "$lint_locout" ]; then
  say "$lint_locout"; fails=$((fails + 1))
else
  say "PASS: no local outside a function body"
fi

# (c) the env-contract check itself: the names the phase stages AS overrides
# (PROMPT_CACHE_GIB=4 etc.) must appear in start.sh's flag-mapping lines.
grep -n 'PROMPT_CACHE_GIB' scripts/start.sh > /dev/null || { say "FIND: PROMPT_CACHE_GIB has no mapping in scripts/start.sh"; fails=$((fails + 1)); }

# (d) arm-distinctness (the w52 burn, round 141): an A/B phase whose two arms'
# staged inputs are IDENTICAL is an A/A — the value gate cannot answer, and
# the window burns before the manual review catches it. Static form: the
# `run_arm <label> "<expr>"` call sites where two consecutive DIFFERENT-LABEL
# arms carry the SAME expression. The honest static catch is narrow (the
# variable-based forms are not provable statically) — the dynamic half is the
# phase's own duty (the aligned-probe-oracle skill's step 0: name each arm's
# distinguishing input and verify it reaches the binary).
lint_arms() {
  python3 - "$TARGET" <<'PYL'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
calls = re.findall(r'\brun_arm\s+(\w+)\s+"([^"]*)"', src)
for i in range(len(calls) - 1):
    (l1, e1), (l2, e2) = calls[i], calls[i + 1]
    if l1 != l2 and e1 == e2:
        print(f"FIND (A/B arms stage IDENTICAL inputs — an A/A; the value gate cannot answer) run_arm {l1} == run_arm {l2}: {e1[:80]}")
sys.exit(0)
PYL
}
lint_armout=$(lint_arms)
if [ -n "$lint_armout" ]; then
  say "$lint_armout"; fails=$((fails + 1))
else
  say "PASS: no trivially-equal A/B arm staging found"
fi

# (e) the no-serve class (the giant4val void, campaign-20261223-150125):
# a phase that talks to the serve (its curls reference /v1/ or /metrics)
# but never starts one (no restart call in its own body) — it measures
# against whatever stack state the PREVIOUS phase left, and a stopped
# port reads as silent zeros inside || guards. The established pattern
# is the prefill phase's health-gate fallback (`restart_fb`) or the
# phase's own `restart` (the v149store form). A phase with NEITHER is
# a void waiting for a window.
lint_noserve() {
  python3 - "$TARGET" <<'PYL'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
marks = [(m.start(), m.group(1)) for m in
         re.finditer(r'if want (\w+) &&', src)]
marks.append((len(src), 'END'))
for (s, name), (e, _) in zip(marks, marks[1:]):
    body = src[s:e]
    talks = ('/v1/chat/completions' in body or
             '/v1/models' in body or '/metrics' in body)
    starts = re.search(r'\brestart \w|restart_fb', body)
    if talks and not starts:
        print(f"FIND (a phase that talks to the serve but never "
              f"starts one — it measures the previous phase's "
              f"stack state; a stopped port reads as silent zeros) "
              f"phase {name}: add a restart/restart_fb gate (the "
              f"prefill health-gate form)")
sys.exit(0)
PYL
}
lint_noserveout=$(lint_noserve)
if [ -n "$lint_noserveout" ]; then
  say "$lint_noserveout"; fails=$((fails + 1))
else
  say "PASS: every serve-talking phase starts or gates its serve"
fi

say "== phase-lint: $fails failing class(es) =="
exit "$fails"
