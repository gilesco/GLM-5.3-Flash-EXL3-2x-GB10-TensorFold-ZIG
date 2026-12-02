# STAGE BRIEF — the fourteenth bump window: v1.3.6 → v1.3.8

## The trigger — fired: TensorFold v1.3.8 (fb00ac31, released 2026-12-02)

The release poke arrived while the thirteenth bump (v1.3.7) sat at void #6:
the CUDA fatbin compiled (the MT=1 wrap held), but the Zig layer refused two
compose defects — a literal `<<<<<<< HEAD` marker in `cuda_load_ahead.zig`
and an undeclared `tile` in `exl3_experts.zig`. Deeper: `groupRows`/`core`/
`combine` in the compose exist in NEITHER merge parent — content no parent
carries cannot be verified against anything. Five voids burned on the
rebase's three layers (the pin, the patch replay, the compile). The v1.3.8
tag makes the v1.3.7 intermediate obsolete: promoting it would mean
repairing a compose whose provenance is broken at depth, then doing the
same rebase again against v1.3.8 a window later.

## The decision (the value gate): KILL the v1.3.7 bump; rebase v1.3.6 → v1.3.8 directly

- The v1.3.7 bump is dead as staged: its compose is broken at the Zig layer
  with content no parent carries; the repair loop cost five GPU windows and
  the compose still doesn't compile.
- The rebase target moves: the compose re-cuts against v1.3.8 (fb00ac31),
  the same protocol (the fork-primary merge rule, the store re-gen, the
  byte-exact round-trip, the battery, the launch last).
- Production holds at v1.3.6 (the watch PIN_TAG stays v1.3.6) until the
  v138val battery qualifies the new compose.

## What v1.3.8 actually carries for our line (read from the release notes,
## not the template)

1. **The Qwen3.8-27B CUDA drafted head fix (#5490, +2.3–3.1% at four
   greedy streams)** — the 1.3.7 four-stream loss fixed via the full-head
   draft hold. Our line: the fork's draft path is our own compose; the
   fix is Qwen-side, not GLM. Desk note: neutral for GLM-5.3-Flash EXL3
   TP=2, but the release's own GB10 CUDA read says "speed flat" on our
   class.
2. **GLM-5.3 TP2 RoCE gather hardening (#5679)**: decode sums the ranks
   and applies hc_post inside the RoCE gather, and the shared expert runs
   beside the routed experts — with `TF_GLM_GATHER_POST=0` /
   `TF_GLM_SHARED_EXPERT=0` restoring the old paths. DEFAULTS CHANGED on
   our exact class: the gather post-hoc is now fused into the gather, and
   the shared expert is side-streamed. Value question: the steady-state
   decode row (the anchors' 77.3) and the prefill row.
3. **Routed TFQ3 on CUDA at TP=2/4 (#5558)** — routed TFQ3 3/4/5-bit
   experts load and run at TP. Our line is EXL3; the routed-TFQ3 path is
   a different quant. Desk note: neutral for our EXL3 serving, but it
   touches the GLM CUDA family surface our compose carries (the family
   module split risk).
4. **Multi-host rank authentication (#3041)**: every rank connection
   proves a shared key with a fresh nonce and an HMAC before its first
   byte — `TF_RANK_SECRET_FILE`/`--rank-secret` required for multi-host.
   **THIS IS OUR CLASS**: production serves GLM-5.3-Flash TP=2 across
   two hosts. Without the secret the ranks refuse to group — the start
   scripts must carry the secret file (a site value in local.sh).
5. **The prompt-cache why-line (#3703)**: `cache=<reason>` of 18 on the
   done line, `/metrics` reason counters — a new observable for the cache
   family's probes.
6. **The per-page disk tier groundwork (#5689 part 1)** — nothing served
   uses it yet.
7. **The GLM GLP steering (Metal-only, #1835)** — desk-killed: Metal.
8. **TFQ3 span/overlap format move (#5341)** — touches the TFQ3 reader
   surface the compose carries.
9. **The engine field-defaults init (#5817 class)**: every engine init
   applies its struct's field defaults — hardening on the init path our
   compose carries.
10. **The done-line fields and /metrics new series (#5695/#3703)** — the
    metrics surface our goshi exporter reads; the exporter may need a
    new series name after the bump.

## Before you upgrade — the checks the release names

- Multi-host groups need the shared rank secret BEFORE upgrading any
  host: `TF_RANK_SECRET_FILE` or `--rank-secret` (the start scripts must
  carry it; a site value).
- Log and metric readers: the done line has new fields and /metrics has
  new series — the goshi exporter's expectations.

## The value-if-yes

- The bump keeps the line current (currency value: 1,483 commits past the
  promoted v1.3.6, including the multi-host auth hardening our class
  NEEDS), with the marriage intact and the witness `80cc3802` IDENTICAL
  (the same-SASS claim v1.3.7 staged stays live here — the EXL3 grouped
  32-member tiles ride v1.3.8's base too).
- The #5679 gather-fusion is a DEFAULT-ON change on our class: the
  battery's decode row could move either way. The value question: the
  steady-state decode row vs the anchors' 77.3, prefill flat.
- The rank-secret requirement is not a value question: it's an upgrade
  requirement — the site's local.sh carries the secret path before the
  battery window starts its serve.

## The kill criteria

- The witness differs → the pin holds at v1.3.6; the same-SASS claim
  dies with the release.
- Any §2 gate, hardmode, or the vision suite FAILs → the pin holds; the
  receipt names the gate.
- The compose fails to compile → the receipt names the layer; the bump
  is voided and re-staged (the six-void class now has a name).
- The rank-secret plumbing fails on our pair → the bump is voided; the
  secret path is fixed site-side first.

## The protocol (the round-141 shape)

1. The compose merge INTO the composed tree (the fork-primary rule).
2. The store re-gen: the convergent replay, the byte-exact round-trip
   against the build's own base (the tag), INDEPENDENT (no writes in
   flight), clean-tree before any existence check.
3. Both fingerprint gates flipped (the store + the head pin
   TF_COMMIT=fb00ac31e4823c7370006a51f60b2727c997a205 — 40 chars).
4. The battery: the witness `80cc3802` IDENTICAL, the §2 gates,
   hardmode, the vision suite, the walls, the bracket.
5. The launch last, the pin holds at v1.3.6 until green.
