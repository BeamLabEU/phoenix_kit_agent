# Claude Review — PR #19

- **Reviewer:** Claude Opus 5.6
- **PR title:** A user's own models for chat, pictures and speech; defaults named as defaults;
  "My assistant" settings in the chat panel
- **Author:** timujinne
- **Date reviewed:** 2027-01-01, as it stands on `main` (after `7feaab8` and `bf713e6`), on
  `phoenix_kit` 3.15.0
- **Merge commit:** `a849f1c`

**Verdict:** sound. No new finding in the feature. One older defect in the migration chain it
extends, fixed here.

## Finding

1. **BUG - HIGH (fixed) — a version that could not be read was reported as `0`.**
   `PhoenixKitAgent.Migrations.migrated_version_runtime/1` ended with `rescue _ -> 0`. It is older
   than this PR, which adds V3 to the same chain. `0` means "not installed here", and
   `mix phoenix_kit.update` answers it with a migration that runs the chain from V1. Rolling that
   migration back goes to version 0, which drops every chat, message and setting. So one failed
   read (a database restarting, an exhausted pool) during an update could leave a dangerous
   migration in the host's repo. The old doc comment called it "only a redundant migration file".
   Core 3.15.0 ships `PhoenixKit.Migrations.ModuleChain` for this case. The chain now reads and
   writes its marker through it: an unreadable version raises `UnreadableError`, and the module's
   own reader, parser and prefix check are gone. The marker format is unchanged, and a table
   without a marker still reads `0`. Test: "a version that cannot be read raises, it is not 0"
   (fails on the old code).

## Checked, fine

- **Whose row is written.** `put_personal_models/3` takes the user from the session, locks the row,
  and casts only the three model columns. `expected:` (added by `bf713e6`) refuses a stale form.
- **What may be chosen.** A new choice must be on the site's list, callable, and fit its task. Going
  back to the default is always allowed. `save_models` takes only the fields the region showed.
- **What is in effect.** The turn, attachments, speech, panel and Telegram read
  `UserConfig.effective/1` or `model/2`; none reads `Config` directly.
- **Migration V3** is additive, can be re-run, and has a `down`.
