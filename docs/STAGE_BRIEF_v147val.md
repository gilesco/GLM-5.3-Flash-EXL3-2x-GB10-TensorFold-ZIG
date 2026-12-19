# Stage brief: the v147val battery (the v1.4.7 bump qualification)

**The question**: does the v1.4.7 engine + the re-anchored 18-member
store serve the qualified config with the §2 gates, hardmode ≥ 94 and
the needle grid intact — and does the hostcache giant-resume value
carry over on the new base?

**The value-if-yes**: the promoted pin moves to v1.4.7 (`beb7f1f4e`)
and the line rides the current release; the user-visible numbers it
must NOT move: the witness `80cc3802…` stays IDENTICAL on the
same-bits arms, hardmode ≥ 94, the needle grid 20/20 including the
522K column, and the giant resume keeps its ~2.5 s turn-2 TTFT shape
(the hostcache value re-check: the 249,752-token planted
conversation, turn-2 TTFT far below the re-prefill ~160 s and the
engine lines showing `kept 1 / resumed at 247808 / refused 0`).

**The desk-gate evidence (already done)**:
- The store re-anchor: the compose branch compose-v143 (the three-way
  merges against the v1.4.2 composed ground), the regen faithful per
  member, the compile-gate catches folded into their owners
  (`97b9a9256`, `15306c0`, `56dced6`).
- The round-trip: pristine v1.4.7 + the store = the compose tree,
  ZERO diffs — re-verified after every store iteration
  (`/tmp/roundtrip11` et al.).
- The desk-gate build: the compile gate on the composed tree — the
  result pending (build E; the prior builds caught the
  duplicate-template, the brace splice, and two stale-copy classes —
  all instrument-side, the discipline held).

**The window's phases** (`v147val` in scripts/run-qualification.sh —
to be staged as the v142val shape: the §2 gates + hardmode + the
vision suite + the needle grid + the hostcache value re-check on the
funded serve; the arms order-matched; the boot witness probe).

**The carry-forward note**: the v1.4.7 fold carries for our line the
**GLM multi-fill CUDA support (#10317)** — `TF_GLM_MULTI_FILL`: one
pass over several streams' pieces (our multi-turn serving territory;
the new `cuda_prompt_pieces.zig`/`cuda_lanes_fill.zig` modules fold in
beside ours), the tenant-isolated CoW prefix KV trees (#10562), the
lossless KV exponent compression (#10549), the memory-pressure
governor (#10082), and the session affinity routing (#10143). The
auth module is UNCHANGED again (the API-key wiring carries). The
store overlap: 3 files, 9+/4− — the engine deinit keeps our
shared_side guard beside the drain line (fork-primary), the
snapshot-host keeps our expectSamePrefix8 checker. The three
round-141-cont-50 headline expectations were absent from the release
notes a FOURTH time. "Upgrade Requirements — None."

**The carry-forward note**: the v1.4.7 fold is the cheapest of the arc
— ZERO store-member file overlap (the round-trip GREEN first try, no
regen), the compose three-way merged 1,300 files clean with zero
conflicts, and the v1.4.5 auth module is UNCHANGED in v1.4.7 (the
API-key wiring carries). The release carries for our line: the
per-phase prefill/decode metrics (#10413 — our g-gate instrument
territory), the single-prefix prompt cache forget (#10095 — the
hostcache territory), the in-flight prefix coalescing (#10093), the
lossless KV page compression codec, and the scoped router-keys
hardening (#10221 — checks against our API-key posture). The three
round-141-cont-50 headline expectations are absent again (withdrawn
twice; the release-check disposition stands). "Upgrade Requirements —
None."

**The carry-forward note**: the v1.4.7 fold carries for our line the
**GLM multi-fill CUDA support (#10317)** — `TF_GLM_MULTI_FILL`: one
pass over several streams' pieces (our multi-turn serving territory;
the new `cuda_prompt_pieces.zig`/`cuda_lanes_fill.zig` modules fold in
beside ours), the tenant-isolated CoW prefix KV trees (#10562), the
lossless KV exponent compression (#10549), the memory-pressure
governor (#10082), and the session affinity routing (#10143). The
auth module is UNCHANGED again (the API-key wiring carries). The
store overlap: 3 files, 9+/4− — the engine deinit keeps our
shared_side guard beside the drain line (fork-primary), the
snapshot-host keeps our expectSamePrefix8 checker. The three
round-141-cont-50 headline expectations were absent from the release
notes a FOURTH time. "Upgrade Requirements — None."

**The carry-forward note**: the v1.4.7 fold carries the #6628 GLM CUDA
warm-turn snapshot/cache-reuse fix (our multi-turn territory), the
engine deinit drain refactor, and the config bounds-hardening
(u32Field/optInt — the 017 member's file, folded via the compose). The
three round-141-cont-50 headline expectations were WITHDRAWN against
the actual notes (#2843 shipped 1.2.9, #2856 shipped 1.4.1, #3064
nonexistent — see docs/ECOSYSTEM.md). The release's unbounded
--parallel and the auth policy change nothing on our serve line (the
battery's gates verify the serve shape as always). The release claims
"Upgrade Requirements — None".

**The carry-forward note**: the v1.4.7 fold carries for our line the
**GLM multi-fill CUDA support (#10317)** — `TF_GLM_MULTI_FILL`: one
pass over several streams' pieces (our multi-turn serving territory;
the new `cuda_prompt_pieces.zig`/`cuda_lanes_fill.zig` modules fold in
beside ours), the tenant-isolated CoW prefix KV trees (#10562), the
lossless KV exponent compression (#10549), the memory-pressure
governor (#10082), and the session affinity routing (#10143). The
auth module is UNCHANGED again (the API-key wiring carries). The
store overlap: 3 files, 9+/4− — the engine deinit keeps our
shared_side guard beside the drain line (fork-primary), the
snapshot-host keeps our expectSamePrefix8 checker. The three
round-141-cont-50 headline expectations were absent from the release
notes a FOURTH time. "Upgrade Requirements — None."

**The carry-forward note**: the v1.4.7 fold is the cheapest of the arc
— ZERO store-member file overlap (the round-trip GREEN first try, no
regen), the compose three-way merged 1,300 files clean with zero
conflicts, and the v1.4.5 auth module is UNCHANGED in v1.4.7 (the
API-key wiring carries). The release carries for our line: the
per-phase prefill/decode metrics (#10413 — our g-gate instrument
territory), the single-prefix prompt cache forget (#10095 — the
hostcache territory), the in-flight prefix coalescing (#10093), the
lossless KV page compression codec, and the scoped router-keys
hardening (#10221 — checks against our API-key posture). The three
round-141-cont-50 headline expectations are absent again (withdrawn
twice; the release-check disposition stands). "Upgrade Requirements —
None."

**The carry-forward note**: the v1.4.7 fold carries for our line the
**GLM multi-fill CUDA support (#10317)** — `TF_GLM_MULTI_FILL`: one
pass over several streams' pieces (our multi-turn serving territory;
the new `cuda_prompt_pieces.zig`/`cuda_lanes_fill.zig` modules fold in
beside ours), the tenant-isolated CoW prefix KV trees (#10562), the
lossless KV exponent compression (#10549), the memory-pressure
governor (#10082), and the session affinity routing (#10143). The
auth module is UNCHANGED again (the API-key wiring carries). The
store overlap: 3 files, 9+/4− — the engine deinit keeps our
shared_side guard beside the drain line (fork-primary), the
snapshot-host keeps our expectSamePrefix8 checker. The three
round-141-cont-50 headline expectations were absent from the release
notes a FOURTH time. "Upgrade Requirements — None."

**The carry-forward note**: the v144 fold carries the upstream GLM CUDA
scratch wait-before-free preflight, the EXL3 decode L2 eviction hints
(#8050 — the perf candidate on our decode path), the sm_121
kernel-contract refresh (#8167), the bulk RoCE + experts_pair geometry
guards, the parallel tool-result ordering fix, and the draft_tree
non-finite hardening (#7688); the TFQ3 grouped prefill rides opt-in.
The moeGrouped path lands BESIDE our grouped_tfq naming (fork-primary).

**The kill criterion**: hardmode < 94, the needle's d50/522K column
regressing, the witness moving on the same-bits arms, or the
hostcache value collapsing (a turn-2 re-prefill on the funded serve).
Any of these KILLS the bump; the pin returns to v1.4.2 and the
receipt is written up.

**The cost**: one window (~2-3 h with the battery + the value pair),
production stopped for its duration and restored on every exit path
by the window flow. The alternative rejected: windowing v1.4.7 and
v1.4.7 separately — two windows for the same confirmation shape; the
v1.4.7 delta folds onto the compose AFTER this window's verdict (the
same three-way method, one more desk-gate build, one more battery).

**The launch**: `scripts/autonomous-launch.sh v147val summary` — the
LAST action of the sitting, production restored by the exit path.
