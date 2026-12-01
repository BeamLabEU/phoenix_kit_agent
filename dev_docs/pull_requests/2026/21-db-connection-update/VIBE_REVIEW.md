# PR #21 — db_connection 2.10.3 (EEF-CVE-2026-133555), plus the post-v0.4.0 changes on main

**Scope:** `fba37fa..a01ca37` — PR #21 (`b57b86b`, lock-only `db_connection`
2.10.2 → 2.10.3), the dependency upgrades on main (`cde4cbc`, `945da0b`), the
CSP-nonce change for the chat panel's hook scripts (`de3740d`, referenced as
#20), and the merge `a01ca37` with Codex's review doc.
**Reviewed:** 2026-12-01

**Verdict:** sound; one small inconsistency fixed (below). No security or
regression issues. Gate green on the reviewed tree.

## Checked, fine

- **PR #21's lock entry is genuine.** The outer checksum in `mix.lock`
  (`ff441940…d83cb`) equals the SHA-256 of the published
  `https://repo.hex.pm/tarballs/db_connection-2.10.3.tar` (verified by
  download), and the inner checksum is the one Hex lists. `mix hex.audit`
  reports no retired or advisory packages on the merged tree, so the
  EEF-CVE-2026-133555 fix is in and nothing else regressed. The version
  satisfies both consumers (`postgrex` 0.23.0 and `ecto_sql` 3.15.0 require
  `db_connection ~> 2.9`). As a library the module does not lock consumers'
  deps — the note stands as in Codex's review.
- **The dependency upgrades keep every `mix.exs` pin.** `phoenix_kit`
  3.7.0 → 3.10.0 (within `>= 3.5.0 and < 4.0.0`), `phoenix_kit_ai` 0.31.0 →
  0.32.0 (within `~> 0.27`), `mdex` 0.14.7 → 0.15.0 with `mdex_native`
  0.3.2 → 0.3.5 (within `~> 0.13`; mdex 0.15.0 requires `mdex_native >= 0.3.4`),
  `ecto`/`ecto_sql` 3.14 → 3.15, `leaf` 0.13.2 → 0.13.7, plus transitive
  (`ex_aws`, `hackney`, `h2`, `wax_`, …). The ten `mdex` 0.14.8 advisories
  Codex flagged are gone with 0.15.0 — `mix hex.audit` is clean.
- **The CSP-nonce chain is complete end to end.** Core's
  `LayoutWrapper` renders every module header widget with
  `session: PhoenixKitWeb.CSP.nested_session(widget.session)`
  (`layout_wrapper.ex:1281`), so the dock's widget session carries the page's
  nonces; `on_mount PhoenixKitAgent.Web.CSP` in `Web.Dock` restores them in
  the nested view's process (core's `on_mount/4` reads the
  `"phoenix_kit_csp_nonces"` session key); the dead render is covered by the
  `Integration` plug's process dictionary. All five runtime colocated hooks
  in `Web.Dock.Panel` (`.DockState`, `.Feed`, `.Composer`, `.Turn`, `.Waiting`)
  carry `nonce={PhoenixKitAgent.Web.CSP.nonce(:script)}`; `grep` confirms no
  other `<script>`/`<style>` in `lib/`. Feature detection
  (`Code.ensure_loaded?` + `function_exported?` behind
  `@compile {:no_warn_undefined, PhoenixKitWeb.CSP}`) means an older core in
  the pin range renders no attribute, exactly as before — and the dock tests
  assert both cases (nonce rendered from the session; no attribute without).
- **The lint test is real.** `csp_inline_tags_test.exs` scans
  `lib/**/*.{ex,heex}` (docs, HEEx comments and comment lines blanked first)
  for nonce-less inline tags and inline event handlers, and asserts the five
  runtime hooks are among the scanned tags with the nonce. It fails the build
  on a new violation; the four tests pass.
- **The gettext churn in `de3740d` is reference lines only** — zero
  non-`#:` lines changed across the six catalogues, so no msgid moved or
  drifted; `translations_test` passes in the suite.

## Findings

1. **IMPROVEMENT - LOW (fixed here) — the lint whitelisted a function that did
   not exist.** `csp_inline_tags_test.exs` accepts an opening tag containing
   `CSP.attr(`, but `PhoenixKitAgent.Web.CSP` had no `attr` function, so the
   allowance was dead (a tag using it would not compile). Added a
   feature-detected `attr/1` (parity with core's `attr/2` for a tag written as
   a string: ` nonce="…"` or `""`), plus `test/phoenix_kit_agent/web/csp_test.exs`
   (4 tests: `on_mount/4` restores the widget session's nonces and `nonce/1` /
   `attr/1` read them; an empty nonce reads as none; a session without nonces
   stores none; the `:script | :style` guard). No behavior change for the
   hooks — `attr/1` is for future string-built tags the lint already allows.

## Verification

- `mix test` on the reviewed tree (PostgreSQL at `postgres-test`): **1543
  tests, 0 failures** (1539 before this review + 4 new `CSPTest` tests).
- `mix precommit`: exit 0 — format, `compile --warnings-as-errors`,
  `gettext.extract --check-up-to-date`, `deps.unlock --check-unused`,
  `mix hex.audit` (clean), `credo --strict` (no issues), dialyzer (passed;
  6 skips, all still used per `.dialyzer_ignore.exs`).
- `sha256` of the Hex-published `db_connection-2.10.3.tar` matches the
  lockfile's outer checksum.

## Notes

- PR #21 changes only `mix.lock`; consumers resolve `db_connection` through
  their own lockfiles, so the advisory fix reaches them via their own
  `mix deps.update db_connection` — worth a line in a host's release notes,
  not something this library can force.
- The commit message of `de3740d` references "(#20)"; no PR #20 exists in the
  list (19 → 21), so it was pushed directly. Cosmetic only.
