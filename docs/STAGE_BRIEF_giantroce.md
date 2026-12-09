# STAGE BRIEF — giantroce: the RoCE-gather A/B on the giant-cell d50 boundary

## The question

Is the giant-cell d50 fault's actor the **RoCE group collective** (rank 1
"sums through the group collective"; the gathers' receive-side staging and
doorbell run there) or the **copy path / kept-state lifecycle**? The
attribution matrix (round 202 cont. 7) is complete: the launch path is
clean (sync-each 3-for-3 firing), the sanitizer never fires (full
serialization closes the race window), the fault needs unsanitized timing —
so the actor is work sync-each does NOT serialize: a copy, a memset, or the
RoCE collective. TF_ROCE=0 flips the collective's shape cleanly (two ranks
fall back to NCCL's ring — `roce.zig:42 asked()`).

## The value-if-yes

- **RoCE off → the fault DIES**: the RoCE path is the actor — the fix
  targets the gathers receive-side staging or its doorbell/proxy race on
  rank 1. The fix then rides the RoCE module (a bounded change), and the
  line keeps the RoCE gathers everywhere the fault never reached.
- **RoCE off → the fault PERSISTS**: the copy path / kept-state lifecycle
  is the actor — the next instrument is the pre-clear-between-cells A/B
  (a restart between cells: the accumulation vs. the lifecycle split).
- **RoCE off → the fault MOVES** (a different boundary/shape): the RoCE
  path participates but is not alone — the race window is between the two.

## The arms

- **Arm 1 (roce-on)**: the promoted config verbatim
  (`DENSE_BITS=4 HEAD_BITS=4 KV_CACHE=fp8 CONTEXT=524288 PARALLEL=4
  TF_GLM_GATHER_POST=0 TF_GLM_SHARED_EXPERT=0`) — the fault must
  reproduce (it is 4-for-4 now); a clean run VOIDs the arm (the
  instrument changed the timing somehow — re-verify before reading).
- **Arm 2 (roce-off)**: the same config + `TF_ROCE=0` on BOTH ranks
  (the env-forward prefix rule carries TF_ROCE_ natively — the
  round-202-cont-2 lesson; the container env check is the arm-check).
  The serve line must read `NCCL` in the gather line (the arm-check:
  "RoCE up" ABSENT means the fallback engaged).

## The instrument

The needle522ab load: the 522K column at all five depths
(`--needle-lengths 1 --needle-depths 5` — the step-counts rule), parallel 1.
The receipt reads BOTH arms' rank-1 logs (the round-202-cont-3 capture).

## The stage brief's instrument assumptions — measured, not assumed

- **TF_ROCE=0 reaches BOTH ranks**: `env_args()` forwards `TF_ROCE_*`
  (the prefix rule) — the restart K=V pair rides the same path KV_CACHE
  rides; the container-env check on rank 0 AND the rank-1 log's gather
  line are the arm-checks.
- **The NCCL fallback carries the same correctness**: the gathers fall
  back to `ncclAllGather` (tp_group.zig:89) — the bits are the same (the
  round-139 RoCE-vs-NCCL receipts: the content gates held on both).
- **The d50 boundary is the fault's stage**: the needle522ab load is
  4-for-4 at reproducing it (the round-202-cont-4/5/6/7 receipts).

## The cost

One window: two serves (~90 s each) + two needle522ab loads (~13 min each
at the d50 crash boundary: the crashed arm ends early). No fingerprint
change (the store is the qualified one; TF_ROCE is an env knob).

## The kill criterion

Arm 1 runs clean (the fault does NOT reproduce): the arm is void — the
window re-verifies arm 1 alone before any reading (the fault is
4-for-4; a miss means something in the serving state changed and the
window's instruments are reading a moving target).

## The receipt

`results/<campaign>/40-giantroce.md` — both arms' bench exits, both
ranks' engine logs, the verdict: the actor is the RoCE path / the copy
path / both.
