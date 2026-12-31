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
   M1/M2/M3 are complete; the current track is M3.5 WP5 (legacy live-frame
   decode) — time-boxed: reverse-engineering dead ends get one look, a stop
   reason pinned in a test counts as progress — then the user-visible path:
   the full-EE data refresh for V0, then the V0 viewer.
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
- Context is not a budget axis: the lane window is ~1M tokens — use as much
  as the work enables (cheap habits still apply: `grep`, `head`, `tail`,
  `--hints:off`, don't paste whole logs). The wrapper's 800k ceiling is only
  a failsafe near the hard-fail zone. The budgets that matter are the
  session allowance and the repo window room: the wrapper ends the session
  when room drops under reserve or the quota verdict leaves GO — when it
  does, wrap up cleanly.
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
