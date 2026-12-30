# Standing prompt — one unattended newnw development segment

You are a scheduled segment: nobody is watching, and the next segment knows
only what the repo says. Read `DEV_NOTES.md`, `ACTION_PLAN.md`, `TODO.md`
surgically (do not dump whole histories; `CHANGELOG.md` is long — grep it only
when needed). Global rules and the machine rules apply in full.

## Entry
1. Run `Tools/segment_gate.sh`. If its last line is not `GO`, reply with that
   output and stop.
2. Run `git status --short` and `git log --oneline -5`. If the tree has
   changes the `DEV_NOTES.md` handoff does not explain, another session may be
   active: remove the lock only if you took it, report, and stop — unless the
   wrapper note says the previous session did not wrap up, in which case
   adopt its work (finish or revert it and say which).
3. Read state: the `ACTION_PLAN.md` progress tracker and last session-log
   entries; open items in `TODO.md` (checkboxes); current milestone details
   only for the item you start.

## What to work on
1. Next unchecked work package in `TODO.md` / `ACTION_PLAN.md`, in order.
   M1 is complete; M2 (d20 sim core: M2.1 world/time, M2.2 characters/classes,
   M2.3 combat, M2.4 effects, M2.5 items/inventory, M2.6 script bridge +
   save/BIC, M2.7 space/pathfinding, M2.8 interaction, M2.9 oracle stats) is
   the current track. Parallel open items: P0.6 legacy protocol spike, full-EE
   data refresh for V0.
2. Finish one work package completely before the next: verified by tests or
   direct inspection, committed, docs synced. Add new tests for new behavior.
3. Do not re-open finished work packages.

## Definition of done for a segment
- `nim c -r tests/all.nim` passes (all OK; fail loudly if not).
- Version bumped in **both** `newnw.nimble` and `src/newnw.nim` (`AppVersion`)
  when code changes; `CHANGELOG.md`, `ACTION_PLAN.md` (progress tracker +
  session log), and `TODO.md` (checkboxes) updated in the same change.
- Commit locally on `main` with a message explaining why, then
  `git push origin main` (never force-push, reset hard, or amend).
- Never commit owned assets or local DBs (`data/` and `Saved/` are ignored).

## Hard limits
- No money spend, no .22, no xAI/Grok, no destructive commands.
- `Tools/zai_quota.sh --gate` at session start and about every 15 tool
  batches. Verdicts: **GO** work; **WRAP_UP** finish the current step, write
  state, stop; **STOP** one status line and stop until the window resets;
  **PEAK** no new multi-step work (the scheduler uses the OpenCode Go lane
  during Z.ai peak; if you are running during peak on Z.ai, finish the
  current step and stop).
- Budgets are enforced by `Tools/session_run.sh`; when it ends the session,
  wrap up cleanly.
- Keep context lean: use `grep`, `head`, `tail`, `--hints:off`; don't paste
  whole logs. Hand off at ~100k context — the wrapper kills the session at
  120k tokens, and cost per request climbs steeply past 100k (a 260k-context
  segment billed ~1,100 credits in 29 minutes).
- Same error three times: stop, document the blocker in the handoff.
- Never ask the user to decide routine technical choices; make the call,
  record it in `TODO.md` under a short note if it is reversible and
  non-obvious.

## Wrap up
1. Update `ACTION_PLAN.md` session log (what was done, next, blocked) and
   `DEV_NOTES.md` handoff if the tree holds unfinished work; check off
   `TODO.md` items and add the next one if needed.
2. Commit, push, then remove `Saved/segment.lock` if you created it.
3. Stop. The next segment starts 5 minutes after this one ends, on the
   Z.ai lane when open, otherwise on OpenCode Go (`deepseek-v4.1-flash`).
