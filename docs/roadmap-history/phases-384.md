# Roadmap history — Phase 384

## Phase 384 — Backups that keep days and weeks

`_pick` buckets snapshots by age from now, so the newest always wins day 0 and week 0 and nothing ever ages into day 1: backups keep about 6 hours, and after a 6–24 h outage the first new snapshot prunes every older one. Review of 2026-12-22, issues #947.

Done: `BackupRules._pick` keeps the newest snapshot of each of the newest `count` UTC calendar slots (hour, day, week from
Monday) that hold one. A slot is not an age, so the last snapshot of a day stays that day's, and only slots that hold a
snapshot count, so an outage ages nothing out. Stamps later than now follow the policy on their own. The disk cap thins
older snapshots of a day first, then of a week, then the oldest; the previous snapshot goes only after all of those, and
the one just taken is never dropped.

- Buckets by calendar slot (or the oldest per bucket), so the daily and weekly generations fill as time passes.
- An outage never prunes every older snapshot: the newest N pre-gap snapshots are kept.

**Acceptance criteria**
- Suite with a simulated clock: after 10 days of hourly snapshots the set holds hourly, daily and weekly generations; a 20 h gap keeps the pre-gap snapshots.
