# STAGE BRIEF — giantlaunchsync: the faulting kernel named IN EXECUTION

## The question

Which kernel faults at the giant-cell crash? The three crash instances all
died at `cuLaunchKernel: CUDA_ERROR_ILLEGAL_ADDRESS (700); kernel ?, grid
2048x32x1, block 512x1x1` — the `?` because a sticky 700 surfaces at the
FIRST launch after the fault: the submission-ordered ring names the next
launch, not the one faulting in execution. The round-139 instrument
(TF_GLM_LAUNCH_SYNC: sync the stream after EVERY launch) names the kernel that
faults IN EXECUTION — it pinned plan_scatter exactly this way. It runs on the
v1.4.1-based testing serve after the bump window's gates land.

## The value-if-yes

The faulting kernel's name decides the fix's design:
- **lat_write_fp8_paged** (the fp8 page writer, block 512 — the only glm
  kernel launched at block 512): the page-write path at the kept-state
  boundary — the fix is in the marriage's writer/page-lifecycle.
- **kda_prep** (grid {rows, heads} = 2048x32 at a 2048-row prefill pass):
  the KDA conv-state side — its P/cs inputs are the kept state's rings;
  the fault would name the state arena, not the pages.
- **a chunks kernel** (the PAGED8 reader): the read side of a recycled page.

The crash surface's own shape: the store arm crashed at d50 with the store
grown 844→1,684 pages; the boundary moved one cell later on a fresher store;
page-pressure arithmetic is ruled out (2,680 free at the d50 crash vs ~1,020
needed). The E4M3 page path carries the defect (the three-arm table, round
201); the kept states grow per giant cell.

## The cost

One window, the needle522ab store arm's load (the two 522K cells back to
back) with TF_GLM_LAUNCH_SYNC=1 in the arm's env: every launch syncs, the first
failing sync names the kernel. The sync-each cost ~seconds a prefill at
round 139; the two-cell run costs its wall plus that. The window rides the
v141val window's serve when the bump qualifies (one serve batch, fewer
bigger windows).

## The stage brief's instrument assumptions — measured, not assumed

- **The launch path funnels through ONE wrapper** (`zig/src/cuda/launch.zig`
  `launch()` — every plain and Ex launch goes through `launched()`; the sync
  instrument lands there once). The round-139 instrument landed as a tranche
  patch on the then-compose; this time it lands as `023-launchsync.patch`
  against v1.4.1 (the compose tree rebuilt at compose-v141), gated on
  TF_GLM_LAUNCH_SYNC env — the env-forward path (TENSORFOLD|TF_GLM|TF_HEAT|TF_ROCE
  |TF_KV|NCCL prefix rule) carries `TF_GLM_LAUNCH_SYNC` natively.
- **The sticky-error surface**: the fault surfaces AT a `cuLaunchKernel`
  call as a sticky return (all four instances logged `kernel ?`); the
  sync-each arm ran once (campaign-20261208-232141) and PROVED the launch
  path clean — every launch on both ranks synced through two full 432K
  prefills, the two cells completed, and the poison surfaced at d50 from
  an operation OUTSIDE the launch path (a copy, a memset, the RoCE
  collective, or an NCCL transport buffer). Rank 1 is consistently the
  faulting rank; rank 0 only notices.
- **The sanitizer arm (GLSAN_SAN=1) is the address-level instrument** (the
  round-139 KSHARD_SAN method applied to the serve): rank 1 under
  `compute-sanitizer memcheck` via `RANK1_WRAP`+`RANK1_IMAGE` (the
  round-113 hooks; the build image ships the sanitizer, the runtime image
  does not — the build image ships to the worker first). The report names
  the faulting ADDRESS and the nearest allocation, which settles whose
  buffer the walk-off touched (the RoCE gather's staging, the page table,
  the kept-state page, or the fixed arena). One instrumented rank keeps
  the RoCE handshake unsynchronized; TF_GLM_LAUNCH_SYNC stays unset in
  this mode (the sanitizer serializes and subsumes it — the round-139
  lesson: the fault MOVES under serialized execution, position-independent
  evidence beats position evidence when a race is in play).
- **The patch must NOT ride production unsynced**: it lands in the store as
  an INERT member BEFORE the bump window — the round-191 lesson applied to
  the instrument itself: the compile gate must cover the FINAL tree in the
  staging sitting, not first compile inside a GPU window. The knob defaults
  off — no serve path reads TF_GLM_LAUNCH_SYNC, the launch path's only change
  is one lazy env read per process, so the v141val gates measure the bump's
  content with the instrument present-but-inert. The giant window runs the
  SAME image with TF_GLM_LAUNCH_SYNC=1 explicitly (one image for both windows;
  no fingerprint churn mid-round). DECIDED: 023-launchsync.patch joins the
  store and config.sh's PATCHES default NOW; production's promotion sync
  carries it (knob off) with the bump.

## The kill criterion

The two cells complete clean under sync-each (the instrument changed the
timing enough to dodge the race): the receipt records the run and the
instrument re-arms at the NEXT giant boundary — do not re-run the same
window more than twice before the instrument itself is re-reviewed.

## The receipt

`results/<campaign>/39-giantlaunchsync.md` — the faulting kernel's name and
grid, the launch number, both ranks' lines; the fix-design sitting reads it.
