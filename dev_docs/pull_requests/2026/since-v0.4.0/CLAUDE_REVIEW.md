# Review of the changes since v0.4.0

**Scope:** `v0.4.0..8364fe7`: the CSP nonce on the chat panel's hook scripts
(`de3740d`, "#20", pushed directly), PR #21 (`db_connection` 2.10.3) and the
dependency upgrades (`cde4cbc`, `945da0b`, `8364fe7`), and the follow-up review
that added `Web.CSP.attr/1` (`f28005b`).
**Reviewed:** 2026-12-05
**Also asked for:** raise the `phoenix_kit` requirement and simplify what that
allows. The user wrote "5.10.0", but Hex has no such release; the newest is
3.10.0, which is also the lock. This review reads it as a floor of 3.10.0.

**Verdict:** sound. No bugs in the CSP change. With the floor raised, the
feature-detecting wrapper it added has no remaining purpose. It was never
released, so it is removed here.

## Checked, fine

- **The nonce chain works end to end on core 3.10.0.** `LayoutWrapper` passes
  `PhoenixKitWeb.CSP.nested_session/1` to each header widget. The dock's
  `on_mount` restores the session key `"phoenix_kit_csp_nonces"` in the
  LiveView's own process, and the dead render reads the request process's
  dictionary, which `Plugs.Integration` fills. Core's `on_mount/4` stores only
  usable values (`from_session/1`: a binary, never `""`), so `nonce/1` returns
  `nil` or a real nonce. The wrapper's own `""` filter repeated that check.
- **LiveView 1.2.15 documents a nonce on the runtime hook tag** as the way to
  use runtime hooks under a CSP (`colocated_hook.ex`). All five hooks have it.
- **The lint test** (`csp_inline_tags_test.exs`) still sees the five runtime
  hooks and checks for the nonce expression. It is updated to name core's
  function.
- **Lock changes since the last review** (`8364fe7`): etcher 0.29.4, gettext
  1.1.0, leaf 0.13.10, mdex 0.15.1 / mdex_native 0.3.6, tessera 0.3.13 and
  yaml_elixir 2.13.0 all fit their requirements. `mix hex.audit` is clean.
  `gettext.extract --check-up-to-date` passes under gettext 1.1.0, so the
  catalogues need no new churn.

## Findings

1. **IMPROVEMENT - MEDIUM (fixed): the phoenix_kit floor was below the CSP
   support the panel now relies on.** `PhoenixKitWeb.CSP` and
   `nested_session/1` first shipped in core 3.10.0, but `mix.exs` still allowed
   `>= 3.5.0`. A host on 3.5–3.9 got the feature-detected fallback and needed
   `script-src 'unsafe-inline'`. The README described that case, but nothing
   enforced it. The requirement is now `>= 3.10.0 and < 4.0.0`, matching the
   lock. Hosts below 3.10 must upgrade core, which is the release's upgrade
   note.
2. **IMPROVEMENT - LOW (fixed): `PhoenixKitAgent.Web.CSP` removed.** At a 3.10
   floor, every `Code.ensure_loaded?/function_exported?` branch in it is dead.
   `nonce/1` repeated core's usable-value filter, and `attr/1` repeated core's
   `attr/2` default. The module appeared after v0.4.0 and was never published,
   so removing it breaks no host. `Web.Dock` now uses
   `on_mount(PhoenixKitWeb.CSP)`. `Web.Dock.Panel` uses
   `nonce={PhoenixKitWeb.CSP.nonce(:script)}`. `csp_test.exs` only tested the
   wrapper delegating to core, so it is deleted. The dock tests still cover the
   behavior: the nonce is rendered from the widget session, and no attribute is
   rendered without one. The branch for a core without `PhoenixKitWeb.CSP` is
   gone from the dock test.
3. **NITPICK (fixed): stale "older cores lack it" notes about the audio
   recorder.** `AudioRecorder` shipped in core 3.4.0, below even the old floor.
   The `Code.ensure_loaded?` check stays, because the test stand-in
   (`:audio_recorder`, `dock_voice_test.exs`) switches the microphone off
   through it. The comments in `Web.Dock` and `Web.Dock.Panel` and the note in
   AGENTS.md now give that reason. The "3.5 floor" notes in AGENTS.md (Telegram
   `download_file/3`, `link_writes?/0`) and the README's requirement lines now
   say 3.10.

## Not changed (on record)

- **`Telegram.Client.can_download?/0`** stays. It is a callback the test
  client implements, and AGENTS.md already says it remains for that reason.
- **`Config.transcribe?/0`** feature-detects `PhoenixKitAI.transcribe/3`
  because the `phoenix_kit_ai` requirement (`~> 0.27`) predates it. Removing
  it would mean raising the AI floor. The user did not ask for that, so it is
  left for a separate decision.

## Verification

- `mix precommit`: exit 0. Covers format, `compile --warnings-as-errors`,
  `gettext.extract --check-up-to-date` (after re-extracting; only `#:`
  reference lines moved), `deps.unlock --check-unused`, `hex.audit` (clean),
  `credo --strict` and dialyzer (passed; 6 skips, none unnecessary).
- `mix test` against PostgreSQL: **1539 tests, 0 failures**. That is the 1543
  of the last review minus the 4 removed `CSPTest` tests. Both dock nonce tests
  pass on core 3.10.0.
