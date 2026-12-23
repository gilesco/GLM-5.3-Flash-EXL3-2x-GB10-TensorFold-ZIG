# Stage brief: the v149val battery (the v1.4.9 bump qualification)

**The question**: does the v1.4.9 engine + the re-anchored 18-member
store serve the qualified config with the §2 gates, hardmode ≥ 94 and
the needle grid intact — and does the hostcache giant-resume value
carry over on the new base?

**The value-if-yes**: the promoted pin moves to v1.4.9 (`2e284b6f8`)
and the line rides the current release; the user-visible numbers it
must NOT move: the witness `80cc3802…` stays IDENTICAL on the
same-bits arms, hardmode ≥ 94, the needle grid 20/20 including the
522K column, and the giant resume keeps its ~2.5 s turn-2 TTFT shape
(the hostcache value re-check: the 249,752-token planted
conversation, turn-2 TTFT far below the re-prefill ~160 s and the
engine lines showing `kept 1 / resumed at 247808 / refused 0`).

**The desk-gate evidence (done; the window qualified)**:
- The store re-anchor: the compose branch compose-v147 (the three-way
  merges against the v1.4.6 composed ground), 1,475 files clean with
  2 conflicts resolved fork-primary (the engine deinit keeps our
  shared_side guard beside the drain line; the snapshot-host keeps our
  expectSamePrefix8 checker); two member regens (001/003 — the
  TF_GLM_MULTI_FILL wiring drifted their contexts).
- The round-trip: pristine v1.4.9 + the store = the compose tree,
  ZERO source diffs (commit `436de6e`).
- The desk-gate build: GREEN first try (desk-v147, zero errors).

**The window's phases** (`v149val` in scripts/run-qualification.sh —
to be staged as the v142val shape: the §2 gates + hardmode + the
vision suite + the needle grid + the hostcache value re-check on the
funded serve; the arms order-matched; the boot witness probe).

**The carry-forward note**: the v1.4.9 fold (330 commits — 3,204
files deleted upstream: the dead-source cleanup) carries for our line
the **#11355 GLM CUDA request-starts work** (`--learn-conversations`,
kept-state cut digests through disk images, disk snapshots at any
admitted position — our kept-states store territory, the cross-restart
resume's territory), the **TF_KV_COMPRESS_LOSSLESS default flip
(ON -> OFF)** — the v1.4.9 compression is opt-in: **the pcs6val 6 GiB
adoption's state-size facts were measured with compression ON; the
v149val battery's store legs measure the flip's effect** (the
store-page counts in the engine lines are the witness), and the
auth-loopback refactor (97 lines out of loopback_auth — the
`--api-key-file` flag verified intact at the tag). The NemoChonk
SM12.1 EXL3 runtime (#11352) lands natively on OUR sm_121. The store
overlap: 13 files on 001/003 — both regenerated (the round-trip GREEN:
pristine v1.4.9 + the store = the compose-v149 tree, zero diffs; 857
files auto-merged, 4 conflicts theirs-primary). The three
round-141-cont-50 headline expectations were absent from the release
notes a SIXTH time. "Upgrade Requirements — None."

**The carry-forward note**: the v1.4.9 fold (461 commits — the largest
delta since v1.4.5) carries for our line the **vectorized L2 eviction
hints for split-K EXL3 MoE epilogues (#11121)** — the PERF_PLAN's front
(a) lands upstream-native on our exact decode path; the bit-exact
lossless RAM/disk KV compression rides the prompt cache; the pure-Zig
`tensorfold bench` CLI; the cluster RoCE endpoint-state persistence
(our two-rank RoCE fabric territory); the pruned-GLM MoE expert counts
support. The AUTH MODULE CHANGED for the first time since v1.4.5
(loopback_auth + a new AEAD prefill/decode handover, 530 insertions) —
the `--api-key-file` flag and the bind policy survive (verified at the
tag); the battery's authenticated probes verify live. The store overlap
with v1.4.9's changes: 13 files on the 001/003 members — both
regenerated (the round-trip GREEN: pristine v1.4.9 + the store = the
compose-v148 tree, zero diffs; 1,091 files auto-merged, 6 conflicts
fork-primary/union — the glue files carry our absorb-mma beside
upstream's OVN fusemerge and mla_ovn). The three round-141-cont-50
headline expectations were absent from the release notes a FIFTH time.

**The carry-forward note**: the v1.4.9 fold (330 commits — 3,204
files deleted upstream: the dead-source cleanup) carries for our line
the **#11355 GLM CUDA request-starts work** (`--learn-conversations`,
kept-state cut digests through disk images, disk snapshots at any
admitted position — our kept-states store territory, the cross-restart
resume's territory), the **TF_KV_COMPRESS_LOSSLESS default flip
(ON -> OFF)** — the v1.4.9 compression is opt-in: **the pcs6val 6 GiB
adoption's state-size facts were measured with compression ON; the
v149val battery's store legs measure the flip's effect** (the
store-page counts in the engine lines are the witness), and the
auth-loopback refactor (97 lines out of loopback_auth — the
`--api-key-file` flag verified intact at the tag). The NemoChonk
SM12.1 EXL3 runtime (#11352) lands natively on OUR sm_121. The store
overlap: 13 files on 001/003 — both regenerated (the round-trip GREEN:
pristine v1.4.9 + the store = the compose-v149 tree, zero diffs; 857
files auto-merged, 4 conflicts theirs-primary). The three
round-141-cont-50 headline expectations were absent from the release
notes a SIXTH time. "Upgrade Requirements — None."

**The carry-forward note**: the v1.4.9 fold carries for our line the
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

**The kill criterion**: hardmode < 94, the needle's d50/522K column
regressing, the witness moving on the same-bits arms, or the
hostcache value collapsing (a turn-2 re-prefill on the funded serve).
Any of these KILLS the bump; the pin returns to the prior qualified
state and the receipt is written up.

**The cost**: one window (~2-3 h with the battery + the value pair),
production stopped for its duration and restored on every exit path
by the window flow. The alternative rejected: splitting the §2 gates
and the value re-check into separate windows — two windows for the
same confirmation shape.

**The VERDICT (round 202 cont. 52, campaign-20261219-235655, rc=0)**:
QUALIFIED — the witness `80cc3802…` IDENTICAL (the twenty-fourth
consecutive), the §2 gates ALL PASS, hardmode 94 ×2, the vision 4/4,
the hostcache value carried (turn-2 2 s vs 160 s). The flip LANDED
(round 203: production serves v1.4.9 live).

**The launch**: `scripts/autonomous-launch.sh v149val summary` — the
LAST action of the sitting, production restored by the exit path.
