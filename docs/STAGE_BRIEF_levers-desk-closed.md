# STAGE BRIEF DECISION RECORD — the two levers NOT windowed:
# mtpchainval (MTP_CHAIN) and copyshareval (COPY_SHARE)

Both briefs below are DESK-CLOSED without a window: the gating
desk-check (the v1.4.2 code, read at the tag) shows neither lever can
engage on the line's qualified serving config. A window would measure
an OFF arm twice. The record preserves the value questions so a future
config change re-opens them cheaply.

---

# mtpchainval — desk-closed: the lever is INERT on our serve

## The value question (recorded)

Would keeping native MTP draft IDs on the GPU between depths (the
picks download once a round instead of per step) move the decode row?
Upstream's claim (#5149): every output bit unchanged, a decode lever
at TP=2.

## Why it closes at the desk

The engine's own gate (cuda_engine.zig at the v1.4.2 tag):

    if (o.settings.mtp_chain and o.mtp and !o.drafter and world == 2 and !c.dsa)
        e.mtp_pick = try m.mods[6].function("tf_glm_mtp_pick");

The lever requires `!o.drafter` — NO DFlash2 drafter — and `o.mtp`,
the checkpoint's native MTP head. Our qualified serve runs
**`DRAFTS=1` with DFlash2** (`--drafter`): the draft path IS DFlash2,
so `mtp_chain` can never set `mtp_pick` and the knob is inert by
construction. A/B-ing it would compare the OFF arm with itself.

## The re-open conditions

- The line switches drafts to the checkpoint's native MTP head
  (`DRAFTS=0` with the MTP head serving the drafting) — then the
  lever engages and a window earns its keep.
- Or a future engine change composes the chain with DFlash2 (watch
  the release notes; the qwen3_5 `TF_QWEN_STARTS_MERGE` shape is the
  template upstream used there).

---

# copyshareval — desk-closed: the lever is REFUSED on our serve

## The value question (recorded)

Would letting shared rounds' priority copies take the lone ramp (to a
stream's share of the rows) move the concurrent decode row? Upstream's
claim (#3333): every reply equal to its alone run.

## Why it closes at the desk

The engine's own gate (cuda_copy_policy.zig at the v1.4.2 tag):

    pub fn policy(drafts: bool, asked: bool, share: ?[]const u8) !Policy {
        const wide = try environment.value(bool, share_switch, share, false);
        if (wide and !asked) return error.GlmCopyShareWithoutCopies;

`TF_GLM_COPY_SHARE=1` **without `TF_GLM_COPIES=1` is refused at
startup, not read as off** — the lever is a widening of the priority-
copies mechanism (`TF_GLM_COPIES=1` and drafts required). The
qualified container env carries no `TF_GLM_COPIES` (verified live on
the promoted serve), so the knob alone refuses the serve — the A/B
would first have to adopt `TF_GLM_COPIES=1`, a SECOND unqualified
mechanism, to test the first. That is two value questions in one
window, which the discipline layer refuses.

## The re-open conditions

- `TF_GLM_COPIES=1` earns its OWN value brief and window first (the
  priority-copies mechanism on our shape — upstream's cost table in
  the same file prices a window's ms by rows, the substrate the
  lever widens). If the copies base qualifies, the share widening
  gets its own brief on top.
- Or upstream changes the gate to compose with the copy-out store's
  default copies behavior (watch the release notes).
