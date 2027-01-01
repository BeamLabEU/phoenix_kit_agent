# Claude Review — the core floor raised to 3.15.0

- **Reviewer:** Claude Opus 5.6
- **Date:** 2027-01-01
- **Scope:** `phoenix_kit` `>= 3.15.0 and < 4.0.0` (was `>= 3.14.1`), and what core 3.15.0 changes for
  this module. Done together with the reviews of PRs #19, #21 (merged before) and #22, #23, #24
  (merged now): see their folders in `dev_docs/pull_requests/2026/`.

## Changed

1. **BUG - HIGH: the migration chain's version is read through core's `ModuleChain`** (new in 3.15.0,
   hence the floor). A failed read raises and is no longer `0`. Details in the review of PR #19.
2. **BUG - MEDIUM: a panel closed by a script could open again by itself.** See the review of PR #23.
3. **IMPROVEMENT - MEDIUM: what is left of an upload is tested.** Since 3.15.0
   `ResumableUpload.consume/3` gives each entry a name of its own for the file (`….taking`), which
   stays until it is released. The panel does release it (`drop_entry/2` consumes the entry again),
   but the tests looked only at the old name and would have missed a copy of the user's file under
   the new one. They now check the whole directory; only core's empty `.done` marker may stay.
4. **IMPROVEMENT: the panel is checked with core's new `PhoenixKit.Test.CSP.assert_nonced/2`:** every
   inline tag it renders, core's components included, not only the module's five hooks.
5. **NITPICK: notes that were no longer true.** The chat list's `chat_time/1` said that core's
   `time_ago` writes English (localized in 3.15.0); `own_link/1` said that two entries always share
   one file (now only where the directory takes no hard links).
6. **NITPICK: `comeonin` removed from `mix.lock`.** Nothing has used it since the last dependency
   update, and `deps.unlock --check-unused`, a step of `mix precommit`, failed on it.

## Looked at, not changed

- **`chat_time/1` stays** beside core's `<.time_ago>`: it writes the words out ("5 minutes ago"), core
  has the short form ("5m ago"). Switching would change what users read.
- **`own_link/1` stays** for the case without hard links.
- **The limit notice's type** does not use the new `render:`, `email:` or `channel_defaults:`. The
  watchers still get one text in the site's language; `render:` could write it for each reader. That
  is a feature for a PR of its own.
- **`RetentionWorker`** already names its unique `states:` without `:suspended`, as core now does.
- **`API.Confirm`, `API.Executor`, `Telegram.Linking`:** their changes in 3.15.0 do not touch what this
  module calls.

## For the release notes

A host needs `phoenix_kit` 3.15.0, which asks for the kit's vendored JavaScript to be reloaded.

## Verification

- `mix test` against PostgreSQL on core 3.15.0, run in three partitions: **1549 tests, 0 failures**
  (410 + 392 + 747). `main` before the merges: 1539, 0 failures.
- Each step of `mix precommit`, run on its own: format, `compile --force --warnings-as-errors`,
  `gettext.extract --check-up-to-date`, `deps.unlock --check-unused`, `hex.audit` (clean),
  `credo --strict` (no issues), dialyzer (passed; 6 skips, none unnecessary).
- The tests for findings 1 and 2 fail on the code before the fix.
- Not checked: the panel in a real browser or a running application.
