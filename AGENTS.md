# AGENTS.md

Guidance for AI agents working on `phoenix_kit_agent`.

## Overview

AI agent module for PhoenixKit: per-user chats stored in the database, file
attachments, a managed system prompt, and a model-and-tools loop over the
PhoenixKit API registry. It implements the `PhoenixKit.Module` behaviour for
auto-discovery by the host application; it is a library, and the host supplies
endpoint and router (`config/` exists only for tests).

**Status: under development.** In place: module registration and the
enable/disable switch (`PhoenixKitAgent`), the module-owned migration chain and
its tables (`PhoenixKitAgent.Migrations`, `PhoenixKitAgent.Schemas.*`), the
permission keys `agent` / `agent.manage`, the module settings and the
Settings → AI Agent page (`PhoenixKitAgent.Config`,
`PhoenixKitAgent.Web.SettingsLive`), the card of what the assistant can use
now on it and on Users → Configure (`PhoenixKitAgent.Web.ToolAvailability`),
the hidden Storage library
(`PhoenixKitAgent.Library`), the user-deletion cleanup
(`PhoenixKitAgent.UserDeletion`), the chats and messages
(`PhoenixKitAgent.Conversations`: session-bound, owner-only; a client writes
only the user's text and never reads raw tool results) and the turn loop
(`PhoenixKitAgent.Turns` with `Turns.Monitor`, `Runner`, `Locks`, `Tools`), the
writes the user confirms (`PhoenixKitAgent.Confirmations`),
the per-user settings (`PhoenixKitAgent.UserConfig`: `effective/1` is the one
place a turn reads them — user value, else module default; `admin_update/4`
for an admin with `agent.manage`, which logs field names to Activity;
`put_personal_instructions/3` for the user's own text), the system prompt
(`PhoenixKitAgent.Prompt`, spec §7.1, with the host's `prompt_addendum` and
`page_context`), the endpoint choice (`PhoenixKitAgent.Models`: only
`phoenix_kit_ai` endpoints that chat, marked for tool support from
`PhoenixKitAI.Capabilities`), the AI tasks of the guard (`ai_tasks/0`:
`agent.chat`, `agent.attachment`), the spending
read from the AI journal (`PhoenixKitAgent.Spend`), Admin → AI Agent → Users
(`PhoenixKitAgent.Web.UsersLive`), the limits and their notices
(`PhoenixKitAgent.Limits`: checked by `Turns.start/6` under the turn's locks;
one notice per limit and period through `phoenix_kit_agent_limit_events`;
notification type `agent_limit` from `notification_types/0`) and Admin → AI
Agent → Spending (`PhoenixKitAgent.Web.SpendingLive`) and the attachments
(`PhoenixKitAgent.Attachments` with `Attachments.Detect`, `Extract`, `Processor`,
`Cmd`, `Bounds`, `Unzip`, `Jpeg`, `Work`) and the chat panel
(`PhoenixKitAgent.Web.Dock`, the module's header widget, with
`Web.Dock.Panel` (markup and hooks), `Web.Dock.Components`, `Web.Dock.Texts`
and `Web.Markdown`) and the optional chat retention
(`PhoenixKitAgent.Retention` with `RetentionWorker`, off by default).

- **Depends on:** `phoenix_kit` (the writes of a live session:
  `allow: :all`, `Executor.redeem_as/6`, the session functions of
  `API.Confirm`, the `OperationPreview` component,
  `Executor.tool_availability/1`; the AI journal's cost in dollars, V223;
  the chat's file input, core's `UploadManager` and `ResumableUpload`, and
  the linked Telegram chat as an actor, `PhoenixKitWeb.CSP` for the page's
  nonces: `>= 3.15.0 and < 4.0.0` in `mix.exs`),
  `phoenix_kit_ai` `~> 0.27` (the AI task guard, tool calling, a call's
  cost from one place, `Request.cost` in dollars; `transcribe/3`, optional,
  for voice), `phoenix_live_view`, and
  `mdex` (already phoenix_kit's) for the markdown of the chat panel.
- **Module key** `"agent"`; settings prefix `agent_`; tables
  `phoenix_kit_agent_*` (marker `pk_agent_schema:<N>` on
  `phoenix_kit_agent_conversations`, read and written through core's
  `PhoenixKit.Migrations.ModuleChain`: a version that cannot be read raises and
  is never `0`, which the update would answer with a migration whose rollback
  drops the chats).
- **Permissions:** `agent` (use the assistant) and `agent.manage` (defaults,
  other users' settings, spending; core auto-grants it to Admin). Do not add an
  `agent.view_all`: it would be auto-granted to Admin too.
- **Admin pages:** every event re-checks the permission against the socket's
  scope and the scope of the session as it is now
  (`PhoenixKitAgent.Web.Access`: `assign_session/2` in mount takes the session
  reference in the connected mount; `session_scope/1` is
  `SessionRef.scope_for_session/2` — the session's active role, never a scope
  rebuilt from the user by uuid): `agent.manage` for the Users page and the
  Settings page, and `Scope.owner?` — not just the tab's `agent.manage`, which
  an Admin holds — for `agent_capture_ai_content` and for changing an Owner's
  settings. A form takes only the fields it offers; the user being edited is
  the one the server opened, never a submitted uuid; a save is refused when
  the shown values changed since the form opened (`admin_update/4`,
  `expected:`). A model or a watcher a form did not offer is refused (and
  `Config.put_default_endpoint/2` / `put_vision_endpoint/2` take only an
  existing endpoint that chats). Pages keep endpoints as `Models.summary/1`,
  never the row with its API key. The admin pages run with `log: false` (an
  event's parameters hold prompts). The module prompt is written without
  core's settings history (which keeps a value in Activity and in the query
  log) and its change is logged as `agent.settings_updated`, field names only;
  every other text a person writes (personal instructions, an admin's prompt
  for a user) is written with `log: false`.
- **Money and turns:** money only from the AI journal (`user_uuid` +
  `metadata.source = "agent"`), never from the module's own messages; every
  model call of the module passes `user_uuid:` and `source: "agent"`; every
  journal row with a cost counts, whatever its status. The journal's `cost`
  is dollars; the module counts whole micro-dollars (`*_micro_usd`), made
  only by `Config.cost_to_micro/1` (half up; a limit's day or month sum is
  rounded once, a message's own cost on its own — a chat's total adds those).
  Turns from the `user` messages with a `turn_ref`. The limit check runs
  under the locks, so the previous turn's spending is in. A turn is never killed
  outright: "Stop" and the deadline ask it to stop between steps
  (`Turns.Monitor.check_stop/0`), and only after `turn_stop_grace_ms` is it
  killed. A "Stop" for a turn whose task is not in this node's registry, while
  the chat's lock is within its TTL, is broadcast on `agent:turn:<turn_ref>`
  (`Monitor.broadcast_stop/1`, the ref only); the monitor subscribes to the
  topic of each turn it runs. Ownership is checked in `Turns.stop/4`, before.
  Nothing answers a Stop but the turn's end: the panel offers Stop again
  (`:stop_unanswered`) when that end has not come within
  `stop_grace_ms + turn_check_ms`.
- **The three models of a user** (chat `endpoint_uuid`, pictures
  `vision_endpoint_uuid`, speech `speech_endpoint_uuid`; migration V3): the
  Settings → AI Agent models are defaults, a model of the user's own replaces the
  default of its task for him. Every reader takes the model in effect from
  `UserConfig.effective/1` (`endpoint_uuid`, `vision_endpoint_uuid`,
  `speech_endpoint_uuid`) or `UserConfig.model/2`, whose `models` say where it
  came from (`:own`, `:default`, `:fallback` when the own one is deleted,
  switched off or without a credential: `Models.usable_uuids/1`), never from
  `Config` directly (`Config.speech?/0` is the site-level question only: the
  Telegram help). Whether an own model fits its task is asked when it is chosen
  (`Models.selection_check/2`), not when it is read. An own model outside the
  list of those users may choose (`agent_selectable_endpoint_uuids`,
  `Config.selectable_endpoint_uuids/0`, empty by default) stays in effect, marked
  `outside_list?` (an administrator set it, or the user chose it while it was on
  the list: removing a model from the list does not revoke it). A user's write is
  `UserConfig.put_personal_models/3` alone — the row of the session's user,
  `UserSettings.personal_models_changeset/2` (the three columns, nothing else),
  a model only if it is "default" or listed, usable and fit for its task; the
  admin's `admin_update/4` takes any model that fits. A picture model of his own
  that can be used describes all of his pictures, also for a chat model that
  sees (`Processor.picture_mode/1`). The AI tasks' `endpoints` list the
  defaults and every user's own model (`UserConfig.endpoint_uuids/1`). In the
  admin pages the Settings models card is the defaults plus its own form for
  the list of models users may choose; Users → Configure has the three fields,
  the refusal of `admin_update/4` is `{reason, needs, field}` for all three and
  is shown at its field, and "in effect" there and the model column of the
  list read `effective/1`'s `models` source, never `own`. The user's side is
  the dock's settings region ("My assistant", `Web.Dock.MyAssistant`, opened by
  the button that used to be the personal instructions'): the three models
  (read-only while the list of models users may choose is empty), the limits
  read-only, the instructions; `save_models` takes the three keys as text and
  calls `put_personal_models/3`, nothing else from the event. A user can always
  go back to the default (`use_default`: one field, a blank value, also while
  the list is empty); a refused save keeps the selection and marks every field
  that cannot be saved (`MyAssistant.refused/4`).
  `Models.summary/1` carries `costs` (per call kind, `reports_cost?/2`) and
  `enabled?`; the pages tag a model whose money is not counted. A switched-off
  endpoint is no new default (`Config.put_*_endpoint` refuse it).
- **Attachments:** session-bound like `Conversations` (`impersonated:` in the
  options); only the owner adds, reads, discards or gets the address of a
  file, an Owner/Admin of the site included. Bytes live in the hidden library
  (`PhoenixKitAgent.Library`) and leave only through `Attachments.url/3`
  (`Storage.authorized_url/4` for the session's scope) — never a Media URL.
  A ready attachment's history line names its Storage `file_uuid`, so a host
  tool can act on the file; a uuid in the model's text is not proof of
  ownership, and such a tool checks it with `Attachments.file_for_user/2`
  (the user uuid from the session's scope, never from the tool's arguments,
  and the file uuid; the caller has checked the session).
  The content, not the name, decides the kind (`Attachments.Detect`). Files are
  processed in a task under `PhoenixKitAgent.Attachments.TaskSupervisor`
  (`children/0`), with a deadline and a heap limit; a failure is a code in
  `attachments.error`, never a parser's message. A workbook is read with
  `Attachments.Unzip` (never `:zip.extract` — declared sizes are the uploader's),
  a JPEG for a model goes through `Attachments.Jpeg.strip_metadata/1`, and
  every temporary file or directory is made by `Attachments.Work` (private,
  random, removed by the supervising process, not the worker that may be
  killed). Storage is given a neutral file name (it logs names). Concurrency is
  `Bounds.concurrent_jobs` (and `jobs_per_user`), enforced by the waiting
  queue `Attachments.Slots` (a place is held by the job process, free when it
  ends); workers run under their own supervisor. A picture reaches the model as
  pixels in its own turn (`Attachments.model_parts/3`, used by `Turns.Runner`)
  only for a model known to take images, asked again as the turn starts (one
  that stopped being known to: no call, the files go back, notice
  `pictures_not_seen`); any other (unknown abilities included) gets a
  description kept in the row, or a `no_vision_model` refusal
  (`Processor.picture_mode/1`). A description is paid: right before it the AI
  module and the session that added the file are checked again (the
  processing gets the session reference), and one user's descriptions are
  made one at a time (`:global` lock), so each sees what the last one cost.
  Files leave a message only when the provider refuses the request (400, 413,
  415, 422), not on a 404 or a 5xx. Every extractor that cuts a file ends
  its text with a `[... the … continues: …]` line (`Extract.continues/1`) —
  keep that for a new kind. Children in `children/0` need ids of their own
  (`PhoenixKitAgent.…`): PhoenixKit.Supervisor starts every module's children
  in one list. Writes
  that bind a file name or its text use `log: false`. Tests that need poppler
  or ImageMagick carry `@tag :poppler` / `:imagemagick` and are excluded, with a
  message, where the program is missing.
- **Attachment types** (`agent_attachment_types`, `Config.attachment_types/0`):
  a sublist of `Attachments.Detect.types/0` (png jpg webp heic pdf xlsx csv txt
  md; unset or unreadable = all of them, so nothing changes for a site that
  never sets it). The server checks it on `Detect`'s `ext` in
  `Attachments.add_checked/5` (`{:error, :type_not_allowed}`, before anything is
  stored; the bridge's pictures too) and on the stored `content_type` of the
  files a turn is started with (`Turns.new_attachments/2`); the panel's
  `accept` is derived from the same list and is never the check. A new kind
  of file needs a name in `Detect.types/0` and `@accept_of` in `Web.Dock`.
- **Retention** (`agent_retention_days`, `Config.retention_days/0`,
  `PhoenixKitAgent.Retention`): empty is the default and deletes nothing — keep
  that for every new path that deletes chats; a stored value that is not 1..3650
  days reads as empty, never as a short period. The nightly
  `RetentionWorker` (`oban_crons/0`) reads the period from the database
  (`retention_days_direct/0`, not the cache) and hard-deletes in batches
  (`FOR UPDATE SKIP LOCKED`; chats whose turn lock is fresh are left, and every
  chat of a user whose own lock is fresh — a turn or a click — judged by the
  database's `now()` as `Turns.Locks` stamps it, never the node's clock). A batch
  locks the chats, then their existing user settings rows with `SKIP LOCKED`,
  and rechecks eligibility before deleting: an uncommitted click-lock update
  must protect its chats too. It deletes chats
  whose last message (`last_message_at`, else `inserted_at`) is older than the
  period, and every chat the user deleted (status `deleted`), at the next run.
  Messages and attachment rows go by `ON DELETE CASCADE`; the Storage files by
  `UserDeletion.release_files/1` after the commit (library files nothing else
  refers to). That release can be missed after the rows are gone (job or node
  stopped, Storage or the database refused), so every run ends with
  `UserDeletion.release_orphans/1`: library files no attachment row refers to,
  older than a day (a request storing a file is never met), go the same way —
  keep that sweep for any path that deletes attachment rows without the file.
  Each release locks the file row (`FOR UPDATE SKIP LOCKED`) across the check and
  the delete, so a deduplicated upload either is seen by the check or fails
  cleanly. The sweep does **not** recover an S3 outage: core's
  `delete_file_completely/1` deletes the row first and only logs a warning when
  the bucket refuses, so no row is left to find — a core follow-up, never
  promise "the photos are deleted" without that caveat.
  Nothing of a chat goes to the log or the Activity entry
  (`agent.retention_purged`: counts and days; a run that fails after it
  deleted chats still records them, `interrupted: true`). The period is
  Owner-only to change
  (`Access.owner?/1` in `save_retention`, like `agent_capture_ai_content`); the
  page previews what a typed value would delete before it is saved.
- **The chat panel** (`Web.Dock`): the widget's session carries only the
  user's uuid and locale (`header_widget_session/1`); the session reference and
  the impersonation flag are read by the panel itself in its **connected**
  mount, never taken from the widget session, params or events, and the static
  render shows nothing of the user. Every event calls `Conversations`, `Turns`,
  `Attachments` or `UserConfig` with them — no Repo query of its own, no
  shortcut through a uuid the browser sent. Model text is rendered only through
  `Web.Markdown` (no `<img>`, no raw HTML, links with domain and
  `rel="noopener noreferrer nofollow"`), a tool call only by its
  `tool_summary`. A refusal is shown through `Web.Dock.Texts`, never as a code.
  The LiveView runs with `log: false` (event parameters are the user's text);
  every `handle_event` / `handle_info` / `handle_async` / upload progress goes
  through `guarded/2`, which catches an exception and logs its class only (a
  crash report carries the event and the whole state) — keep new callbacks
  behind it; `mount` and `render` are not covered. The composer's files go
  through core's upload manager (`UploadManager.allow_upload/3`, the manager
  in the composer) as resumable uploads (`ResumableUpload`: chunks the server
  keeps in its resumable directory (`:resumable_upload_dir` of `:phoenix_kit`,
  else `phoenix_kit_resumable` under the system temp directory: a host should
  point it at a directory only the app can read), `owner:` is the panel's own
  signed-in user,
  never a value from the browser; with `Storage.resumable_uploads?/0` off it is
  LiveView's own uploader and `consume/3` still works). The path given to
  `Attachments.add/4` is the file `ResumableUpload.consume/3` returns
  (`{:postpone, path}` until `add/4` is done; `consume/3` runs the function only
  for a file whole to the declared size, and `drop_entry/2` releases it
  afterwards), never a path from the browser; `add/4` reads its own hard link
  (else copy) of it in an `Attachments.Work` directory (`own_link/1`), since two
  entries of one file share core's assembled file where its directory takes no
  hard links (else core gives each a name of its own, `….taking`) and the first
  one done releases it. `add/4` runs in its task under a
  guard that logs only the exception's class. The manager hands files over a
  few at a time, so a file waiting in the browser is no entry: the composer's
  hook sends `uploads_waiting` with the form and a send is refused while it is
  `1` or an entry is on its way. A file belongs to the chat open when its entry
  came (`bind_entries/1`), not the one open when it is whole; the manager's
  cancel for a whole file is dropped (`keep_finished_upload/3`), since
  `add/4` removes the entry and its file; an upload's refusal is logged once
  per entry.
  Browser hooks are runtime colocated hooks (`runtime` attribute), since a
  dependency's extracted hooks would not reach the host's bundle; they live in
  `Web.Dock.Panel` with the elements that use them (a colocated hook is named
  after its module). An element a hook owns is `phx-update="ignore"` (the
  composer's textarea). A re-join after a lost connection mounts the LiveView
  afresh but calls the hook's `reconnected()`, not `mounted()`: state the
  server must get back (`restore`) is pushed from both. They are inline
  scripts carrying the host's CSP nonce (see "Content-Security-Policy" below).
  `.Feed` keeps a
  reader who scrolled up where they are over a re-join (while the chat is gone it remembers the chat and the distance from the end,
  and ignores the empty feed's scroll events; the place is applied once the
  content is tall enough for it, and only for the same chat back within a few
  seconds with `restored` changed — a new chat then this one starts at its end).
  The hooks are run on a fake DOM
  by `test/js/hooks.test.mjs` (called from `Web.DockTest`, tag `:node`,
  excluded with a message where `node` is missing). The indicator and
  "Stop" come from the server only: while a turn is shown the panel reads the
  chat's lock again every `:turn_check_ms` and lets an ended turn go (with the
  messages it left), and every `restore` changes `data-restored`, so its
  answer patches the whole panel over whatever the browser kept. A daisyUI focus
  dropdown's trigger is a `div` with `tabindex="0"`, never a `<button>`
  (Safari does not focus a clicked button). The panel's header buttons are
  rendered twice (`header_buttons/1`): in the panel's header and, shown only
  with the class `pk-agent-compact` on `<body>`, in the widget — a host's own
  header; the class is the host's, set or removed at any time, and nothing on
  the server follows it. Code that finds a close button looks for
  `[data-pk-agent-close]`, never an id. `.Turn` (`#pk-agent-turn`,
  `data-running`, `data-turn`) tells the page `pk-agent:turn` (`detail.state`
  `start` / `done`) on `window` whenever the panel starts or stops showing a
  turn, told apart by its ref — the host's signal, not a fact about the lock.
  A re-join says nothing until the answer to `restore` (`data-restored`, or
  5 s): the same turn back is no event, so a lost connection never tells the
  host `done` then `start` for one turn. `.DockState` tells `pk-agent:close`
  the same way, from the class `pk-dock-open` leaving `<body>`, not from the
  button: every way to close is one event. The hook's `open` follows that
  class, and the server's "open" (`store/1`) counts only while the class is
  there: the server does not hear of a close by a script.
  Under `pointer-coarse:` every button of the panel is at least 44 px both
  ways (`min-h-11 min-w-11`); a new button gets the same. The compact header's
  show and hide rules are exact opposites
  (`[.pk-dock-open.pk-agent-compact_&]`). "Stop" replaces "Send"
  (one place); a send by Enter while a turn runs is let go by the server, as
  before, and so is a Stop within `:stop_after_send_ms` (600 ms) of this
  panel's Send (the second click of a double click). Core's buttons in the
  composer (the upload manager's, the recorder's) get 44 px on touch from
  `#pk-agent-files` (`pointer-coarse:[&_button]:…`). A chat's "Rename" and
  "Archive" are behind its "⋯", opened and closed by JS commands (kept over a
  patch of the list); Escape closes them from "⋯", an action, or the list
  itself (where Safari leaves the focus of a clicked "⋯").
  The panel's top is `var(--pk-agent-top,4rem)` (a host's header of another
  height): never repeat core's 4rem. A low window is
  `[@media(max-height:30rem)]:`: what stands beside the composer's buttons is
  capped there, so that "Send" stays in view.
- **Prompt input from a browser** (`page:`, `locale:` of `Turns.start/6`) is
  untrusted: `PhoenixKitAgent.Prompt` drops a value with a control character and
  cuts a long one. The host's `page_context: {Mod, :fun}` hook is called as
  `Mod.fun(path, scope)` with the session's scope (the one `Turns.start/6` got
  from `SessionRef.scope_for_session/2`, never `Scope.for_user/1`), or as
  `Mod.fun(path, scope, %{turn_ref:, conversation_uuid:})` when it is exported
  with three arguments (`turn_ref` is the `request_id` its tools get); its text
  is put on one line and cut to 200 characters; a failure logs the reason only.
  It runs in the panel's process under the turn's locks, with no timeout.
- **Writes** (`PhoenixKitAgent.Confirmations`, spec §12 Ф2): the module adds
  no filter of its own and opens nothing beyond core — `visible_for/3` /
  `execute_as/5` with `allow: :all`, `via: "agent"`; whether a session sees a
  module's writes is core's `api_session_write_modules` alone. Core holds
  every write of a session for confirmation; the turn stores it as a `tool`
  message `needs_confirmation` with `confirmation_uuid` and
  `assistant_message_uuid` (V2 of the migrations) and only
  `{status, confirmation_id}` as its result — never a code, the preview or
  the arguments — lets one write of a round wait (a second one, or one whose
  call id another call of the answer shares, is `denied`; so is every read
  after it, "held for confirmation", which the model would never see) and
  **ends the turn: no model call after a round with a waiting write**. A write
  of the same tool and arguments as a card of the chat that still waits is
  `denied` ("already waiting for confirmation"), never a second card. A click
  (`confirm/5`, `reject/5`, `repeat/5`) takes the user's turn lock alone
  (`Locks.acquire_user/4` with a `Locks.click_ref/0`; a 30 s hold, kept fresh
  by a process next to the click for as long as it runs, `Locks.keep_user/4`)
  and is `:turn_running` while a turn runs, `:click_running` while another
  click does; a turn started meanwhile is `:click_in_flight`. It redeems with
  the card's registry name and `Tools.arguments/1` of the raw arguments of its
  assistant message's call (never found by the call id across the chat). The
  outcome is a `notice` with the same `confirmation_uuid` and `tool_outcome`;
  a refusal before core spends the row writes nothing (the card waits, with
  its reason). `failed` only when the handler failed after core spent the row;
  a row core reports `used` with no notice here (its click was lost) is
  `confirmed` once `get_for_user/2` reads it `used`, else the card waits;
  core's `invalid` (the row is gone) is `expired`. With the right to the tool
  gone core withholds `get_for_user/2` (`:forbidden`); the status is then read
  from the user's row (`lookup_for_user/2`), and such a card keeps "Cancel the
  change" (`rejectable?`). A card with no notice that core no longer holds
  (`used`, `rejected`, ran out, gone) gets its notice from
  `Confirmations.settle_lapsed/3` (the panel, on opening a chat, under the
  user's lock only when there is one) and `settle_lapsed_in_turn/2` (a turn,
  under its locks, before the history): only a card core still holds reads as
  waiting to the model, to `waiting_same?/3` and above the feed. A notice the
  chat refuses makes the click `{:error, :not_stored}`. The notice of `changed`, or
  the `expired` one of "Ask again", and the new card are one transaction
  (`Conversations.add_turn_messages/3`). Only these notices, and each card
  with none yet ("[confirmation] waiting: <tool>"), go into the next turn's
  history, as `user` messages with the module's fixed phrase
  (`History.confirmation_phrase/2`); other notices stay out. The panel reads
  the cards with `Confirmations.cards/4` (core's preview via
  `Confirm.get_for_user/2`, rendered with core's `operation_preview`; the
  arguments as escaped text), finds a waiting card older than the page it
  loaded with `Confirmations.waiting_cards/3` (shown above the feed) and runs
  a click in a task under `PhoenixKitAgent.Confirmations.TaskSupervisor`.
  Nothing of the arguments or the preview is logged, here or by core (its
  insert of the row is `log: false`). The test write tool is
  `agenttest.write_item` in `test/support/agent_test_tools.ex`.
  "Ask again" also refuses a duplicate waiting write from a later turn
  (`:already_waiting`, under the click's lock), and an expired card offers
  it only while no card of the chat waits for the same tool and arguments.
- **The AI task guard** (`phoenix_kit_ai`): every model call names its task
  (`task: "agent.chat"` / `"agent.attachment"`); a turn is admitted once in
  `Turns` (`Guard.admit/4`, after `Limits.check/3`, under the locks) and its
  rounds pass `guard_admission:`; the guard's refusals are notices with their
  own codes, all in `Runner.model_failed/4`. The module does not tell anyone
  of a refusal of the AI budget: `phoenix_kit_ai` does. Pixels go to a model
  only when `Capabilities` says `:yes` (never on `:unknown`). The
  off-purpose marker is cut in `Runner.store_answer/5`, before anything is
  stored, only at the very end of the model's own text. It is not cut from
  the AI journal: with `agent_capture_ai_content` on, the captured answer
  there carries the marker and its reason, which every holder of `ai` reads
  — the reason is seen wherever the journal is. A page that saves
  an endpoint for a task checks it with `Tasks.check_selection/2` when it is
  a new choice; the lift of a block goes through `Web.Access` and then
  `Guard.unblock/3` with the session's scope (the guard decides own and
  Owner blocks).
- **Voice** (`PhoenixKitAgent.Speech`): a recording is written down by the
  speech model (`agent_speech_endpoint_uuid`, `Config.put_speech_endpoint/2`,
  the AI task `agent.speech`, needs `[:audio_input]`; validated like the vision
  model on Settings → AI Agent). `Config.speech?/0` is the one question —
  `Config.transcribe?/0` (`PhoenixKitAI.transcribe/3` exists: feature-detected,
  since the requirement of `phoenix_kit_ai` is below the first release with it;
  `config :phoenix_kit_agent, :speech_ai` stands in for the module in tests)
  and a model is chosen; empty = voice off everywhere. On an AI module without
  it Settings does not offer the speech select (it says voice needs a newer AI
  module) and refuses a forged field; a capabilities map without the
  `audio_input` key is `:unknown` for the model (`Models.flag_support/2`, never
  `Map.fetch!`). `Speech.transcribe/4` takes a
  session reference (a site session or a Telegram chat, `impersonated:` in the
  options), never a uuid: it checks the AI module, the session as
  `Conversations.authorize_session/2` does, the size (10 MB) and the user's
  limits (`use: :speech`) — `Speech.check/2` — and asks them **again** under a
  `:global` lock per user, right before paying, so each sees what the last cost
  and a session, a link or a limit that went while it waited is seen. It calls with `user_uuid:`, `source: "agent"`, `task:
  "agent.speech"`, `capture_request_content: false`, `cache: false`; the result
  is `{:ok, text}` or a code (`:speech_off`, `:no_speech`, `:too_long`,
  `:unfit`, `:budget_exceeded`, `:task_blocked`, `:rate_limited`, `:failed`, …,
  texts in `Web.Dock.Texts.speech_error/1`, the guard's and the provider's
  refusals worded as for a turn). Neither
  the audio nor the words are logged or kept. **Telegram:** a `voice` or `audio`
  message (audio files are accepted as well as voice messages) of a linked, fresh, private, non-forwarded chat is a `:voice` job in
  the same `ChatQueue` (its place keeps the order); `Telegram.Turn` checks the
  speech model, the chat's link and rights (`Conversations.authorize_session/2`,
  so `agent.telegram`) the user's limits (`Speech.check/2`) and the length (120 s,
  Telegram's `duration`; a message with none relies on the 10 MB bound) and
  size (10 MB) **before** the
  download (`Client.download_file/3` → core's `Telegram.download_file/3`,
  `{:error, :unavailable}` on a core without it; `Client.can_download?/0` says
  so up front: such a core's voice and pictures are `text_only` and the help
  text has no voice line — every core of the 3.15 floor has it, the check
  stays for the test client), then sends "🎙 Recognised: …"
  (`typing` is sent every 4 s while it recognises, as in a turn)
  and runs the normal `:turn` with the text; any error is a `Texts.speech/1`
  text and 🤷, no turn. **Panel:** the microphone is core's
  `PhoenixKitWeb.Components.Core.AudioRecorder` (`Code.ensure_loaded?`-checked
  so that `config :phoenix_kit_agent, :audio_recorder` can switch it off in tests), id
  `pk-agent-mic`; `{:audio_recorded, "pk-agent-mic", clip}` goes through
  `info/2` (so `guarded/2`) into `start_async(:speech, …)`, whose function runs the call with `detached/1`
  (a task of `Confirmations.TaskSupervisor`, not linked to the panel: a closed
  tab does not cut a paid call short before it is journaled) under
  `safe_transcribe/4` (logs the class only); the panel waits `:speech_wait_ms`
  (2 minutes), then frees the microphone and a late answer is let go; the words reach the composer as the push event
  `pk-agent:dictated` (the textarea is `phx-update="ignore"`) and nothing is
  sent by itself.
- **Pictures from Telegram:** a `photo` (among the sizes of at most 10 MB, the
  largest by pixels, with `file_size` only as a tie-break; when none fits, the
  smallest — never by its place in the list), or a
  `document` whose type is image/jpeg, png or webp, of a linked, fresh,
  private, non-forwarded chat is a `:photo` job (the caption is its text; its
  `media_group_id` the job's `group`). `Telegram.Turn` checks the chat as for
  text (`Conversations.authorize_session/2`, before "👀") and, for each
  picture, what can be known without the file
  (`Attachments.precheck_picture_for_telegram/4`: the site's types of file —
  a photo is `jpg`, a document its MIME type's —, the size limit, a model that
  could neither see nor describe), then downloads it
  (`Client.download_file/3`, 10 MB), and adds it with the **only** attachment
  entry point open to a chat: `Attachments.add_picture_for_telegram/3` — the
  panel's `add/4` flow unchanged (ownership, size, `Detect` by content, only a
  picture is taken: a "picture" that is a PDF is `:unsupported_type`, quotas,
  Library, `Processor`, `Jpeg.strip_metadata`, `picture_mode/1`: pixels, a
  description, or `:no_vision_model` before anything is stored), the bytes
  written to a `Work` scratch directory. The pictures are added **one at a
  time**, each read (`get_for_telegram/2`, `Attachments.TaskSupervisor`
  events or a poll every second, "typing" every 4 s) before the next, so the
  places for descriptions are free in turn; the whole wait is bounded by
  `Bounds` queue wait + process deadline + 10 s (`:telegram_attachment_wait_ms`
  in tests). What no message took is removed by `discard_for_telegram/2` (a
  chat has no panel to discard in) whatever ends the turn (`try … after`) —
  without asking the chat's rights again (a turn refused because they went
  still cleans up), and only a picture the bridge added for the reference's
  user; a turn killed outright cannot, so `sweep_unsent_for_telegram/3` removes
  the user's unsent bridge pictures, in any of their Telegram conversations
  (a `/new` may have followed), older than that wait bound + 5 s before the
  next picture (they would count against `max_attachments_per_message`); only
  the files the bridge added, which are all stored under the name
  `telegram-picture` (the sender's file name is not kept, and `add/4` stores a
  panel upload so named as `telegram-picture (1)`), never a panel upload. The
  turn runs on the
  caption, else "What is in this picture?" in the user's language. The
  pictures of one album are **one turn**: the album's parts are siblings of a
  job of the same group that runs **or waits** in `ChatQueue` (not counted
  among the 3 waiting ones, at most nine; so a part of an album that comes while a job of its album runs or waits is not told "wait a little"); the first
  picture's job waits `:telegram_album_settle_ms` (1 s) and takes the siblings
  (`take_siblings/3`; a waiting job gets its own when it starts; siblings not
  taken run as one job in front of the waiting ones). A part that comes after
  the siblings were taken is a job of its own with its own answer. A refused
  album (the chat's rights) is refused once. At most
  `max_attachments_per_message` pictures go in, the first ones; one short
  message tells how many were left out and how many could not be read.
  Other documents (PDF, sheets) stay refused as text only (the help and the
  refusal say what the bot reads: text, pictures, and voice messages where they
  are on).
- **A linked Telegram chat** is the second kind of actor reference,
  `{:telegram_link, user_uuid, connection_uuid, chat_id}` (core's
  `Linking.actor_ref/2`, built from an update read at the bot, never from a
  text). `Conversations` checks it on every call instead of the session: the
  link now (`Linking.linked_user/2`; gone is `:session_gone`), the session's
  account gate (`SessionRef.scope_for_user/2`, the default role) and the
  sub-permission `agent.telegram` (declared `opt_in: true`; `:forbidden`
  without it). A chat reads and proposes changes as the site does (below):
  `Turns.Runner` calls core with `allow: :all, via: "telegram"`, the reader
  asks the bot for `callback_query` too, and the bridge takes the presses of
  the cards' buttons. Every core of the 3.15 floor lets a chat hold a write
  (`Executor.link_writes?/0` is `true`), so there is no read-only mode, and
  the module calls core's `Executor` and `Confirm` directly (no stand-in core
  in the tests either). `Prompt` gets `channel: :telegram`
  (plain text, absolute links, and the chat's rule on changes instead of the
  site's write rule). `Attachments` refuses a chat with `:not_in_telegram` (but for the
  bridge's pictures, below), and so does `Confirmations` for everything but the presses below.
  Limits, locks and the user's
  own model, instructions and spending are the user's, as for the panel. The
  trusted entry points of a bridge, which take no session and are never for a
  client's event: `Conversations.create_conversation_for/2`,
  `latest_telegram_conversation/2` (the user's latest Telegram chat, and only
  that `chat_id` when one is given), `turn_result/2` (a notice with an error
  code of the turn outranks any text it said; a turn that ended with a change
  held is `{:needs_confirmation, text, card}`, and `turn_error/2` is the error
  that followed the hold), `turn_denied?/2` (the turn asked for a write tool
  and was refused), `put_telegram_card/6` and `telegram_card/2` (where a card
  was sent). The panel marks a chat whose
  `metadata.source` is `"telegram"`.
- **The Telegram reader and bridge** (`PhoenixKitAgent.Telegram.*`, started
  by `children/0`; off by default, the switch is `agent_telegram_enabled` on
  Settings → AI Agent, `agent.manage`). `Reader` is the one reader of the site
  bot (`getUpdates`); the host declares `config :phoenix_kit,
  :telegram_updates_reader, {PhoenixKitAgent.Telegram.Reader, :holds?, []}`.
  `holds?/1` is only `:global.whereis_name/1` (it never calls the process, which
  may be in a long poll), and the name is registered only while the reader
  really polls (switch on, a bot, no webhook). A reader that lost the name
  (`{:global_name_conflict, name}` after a netsplit, or a check before each
  poll) stops reading and is `standby`. An exception in a step lets go of every
  name the process holds (the step may have taken one), so the bot is never
  left held by a reader that does not read. The offset
  (`agent_telegram_offset`, `"<connection uuid>:<update id>:<unix time>"`, written with
  `history: false`; one older than six days is let go — Telegram numbers the
  update after a quiet week at random, possibly below it — and so is a `taken`
  that old; one stored without its time, from before the time was kept, is
  trusted and stamped so the next poll does not answer the last batch again)
  is stored **before** the batch goes on — also from the
  `confirm:` of `Linking.handle_updates/3` — so an update is answered at most
  once; `:busy` leaves it alone and the batch is read again in 2 s. The reader
  also keeps the last id it took (`taken`): a poll asks from the later of that
  and the stored offset (a failed read backs off before polling, including
  after a restart), and an update
  at or below it is not handed on again. A 409
  "Conflict" pauses 60 s (status, one warning per 10 minutes); other errors
  back off 5 → 60 s. `Bridge.handle_update/3` decides (it reads the link and remembers an unlinked
  chat in the limiter's table, sends nothing):
  only a private text message of a chat `Linking.chat_for_update/1` knows, not
  older than 10 minutes; `/start <anything>` never reaches the agent (core's),
  bare `/start` and `/help` get the help text, `/new` a new conversation (the
  chat is authorized — `Conversations.authorize_session/2` — before any
  conversation is made for it, for `/new` and for a message alike),
  forwarded messages and anything but text and voice a fixed refusal (voice: see Voice); an edited message
  or a group is ignored. `Bridge.dispatch/3` runs it: a per-chat serial queue
  (`ChatQueue`: a process per `{bot, chat}`, at most 3 waiting, 20 queues in
  all — a new chat finding them taken asks one idle queue to end first —,
  overflow texts "wait" / "busy"; a batch that came after the switch went off
  in the long poll is left alone (no offset, no reply, no press); a job whose place comes while the switch
  is off is let go unanswered, `Telegram.Turn.run/3`) and the turns in
  `PhoenixKitAgent.Telegram.TaskSupervisor`; the replies that need no turn run
  under their own `ReplySupervisor` and come to a linked chat once in 3 s at
  most for each kind (`Limiter.allow_quick_reply?/3`: a refusal is still told
  right after a help). A queue that cannot start a turn (the
  supervisor is full) answers "busy" and stays. A turn (`Telegram.Turn`)
  subscribes to `agent:conv:<uuid>` **before** `Turns.start/6`, shows 👀, sends
  `typing` every 4 s, then `Conversations.turn_result/2` becomes the answer
  (markdown cleaned to plain text by `Format`, addresses left whole, cut to
  4096 UTF-16 units, one message a second, one retry on a 429) with 👍 — only
  when it was sent and no write tool of the turn was denied (a request to change
  something, `Conversations.turn_denied?/2`; a made-up or refused read tool is
  not one) — or a notice / refusal in the
  user's language (`Telegram.Texts`, `RecipientLocale`) with 🤷. Private answers,
  recognised speech and cards use the actor reference as the destination of
  `Bridge.say/3` / `send_card/4`: the link and rights are checked after a paid
  call and before every outgoing part and retry. An integer destination is
  for fixed replies without account data only. A chat nobody
  linked is remembered for 60 s (`Limiter`) and told once per 10 minutes,
  20 such replies a minute per bot. Nothing of an update's text or the bot's
  token lives in a process state (the reader and the queues are
  `:sensitive` and their `format_status` hides the state, the message and the
  arguments of a failure; a job holds its text only while it runs, in a task
  that catches its own exceptions) or in a log: a failure logs its
  class and the `update_id`. In the test env the reader does not poll by itself
  (`telegram_reader_autostart: false`); `Reader.cycle/2` is one look and one
  poll, and `PhoenixKitAgent.Test.TelegramClient` plays the bot.
- **Changes from Telegram** (`Telegram.Card`, `Cards`, `Press`). The turn ends at the hold as on the site (one waiting
  write, no model call after it), and `Telegram.Turn` sends what the assistant
  said, then **the card**: plain text of core's preview
  (`Approvals.View.preview/1`; a `technical` remainder is cut at 1500
  characters, and rows the site shows past what the card's rows may take are
  counted only — either way then only ❌ is offered) read with the chat's own reference
  (`Confirm.get_for_user/2`) and the buttons ✅ / ❌ whose data is `c:` / `x:`
  and the confirmation's uuid and nothing else. A card that could not be sent
  is one message that sends the person to the site, and 🤷. Where it went is
  kept in `conversation.metadata["telegram_cards"]` (bot, chat, message; the
  newest 50; one row-locked write, `Conversations.put_telegram_card/6`).
  The row is the chat's (core binds it by `context`); a row of the site is
  `:foreign` / `other_origin` to the chat, and the chat never settles or doubles
  it (`waiting_same?/3` reads it with `lookup_for_user/2`). A press
  (`Bridge` → `Press`, a task of the `ReplySupervisor`, never the chat's queue):
  10 a minute per chat, a private chat, linked, strict data, then
  `Confirmations.precheck/2` (the card by its confirmation, in a conversation
  of this user and this chat, however old; its notice; the row's status) — a
  refusal is a toast and, for a card that is gone, ran out or was handled, an
  edit without buttons; otherwise the message is remembered, an **empty**
  `answerCallbackQuery` goes out, then `Confirmations.confirm_press/3` /
  `reject_press/3` (the site's click under the user's lock, `via:
  "telegram"`). A press that did not go through and left the buttons is a line
  under the card (re-read right before the edit). The outcome itself is shown
  by `Cards.notice_added/1` only, called from `Conversations` once a `notice`
  with a `confirmation_uuid` is committed in a Telegram conversation — also
  when the site wrote it — in a task, for the bot the card was sent by, with
  the switch on: the edit to the outcome, and for `changed` the new card (only
  while the chat is still linked to the card's owner). A
  card that runs out untouched keeps its buttons until pressed. Without
  `agent.telegram` neither ✅ nor ❌ works; without the right to the tool ✅
  is refused and ❌ works.
- **Boundaries:** nothing about orders, customers or other host domain data
  lives here — the module only knows "tools from the registry". Model calls,
  budget and the request journal stay in `phoenix_kit_ai`.

## Content-Security-Policy

The module works under a host policy like `script-src 'self' 'nonce-…'`
(core's `guides/content-security-policy.md`). Rules:

- **Every inline `<script>` / `<style>` carries the host's nonce**:
  `nonce={PhoenixKitWeb.CSP.nonce(:script)}` (`:style` for a style; core's,
  `nil` — no attribute — when the host set none; `PhoenixKitWeb.CSP.attr/1`
  for a tag written as a string). The five runtime colocated hooks of
  `Web.Dock.Panel` have it:
  LiveView copies the nonce from the tag when it re-creates a runtime hook.
- **A nested LiveView restores the nonces itself.** The dock is rendered with
  `live_render/3` and skips the live session's `on_mount`; core hands the
  nonces over in the widget's session and `on_mount PhoenixKitWeb.CSP`
  (in `Web.Dock`) puts them back. A new nested view takes the same line.
- **No inline event handlers** (`onclick=`, `onerror=` …), in markup or in HTML
  a hook builds: no nonce covers an attribute. Use a `phx-` binding,
  `Phoenix.LiveView.JS`, or a hook.
- `test/phoenix_kit_agent/web/csp_inline_tags_test.exs` enforces the tag and
  handler rules over `lib/`. Inline `style="…"` attributes are not covered
  (a host keeps `style-src-attr 'unsafe-inline'`).

## Commands

```bash
mix deps.get
mix test                     # needs a local PostgreSQL (test DB phoenix_kit_agent_test)
PK_AGENT_SKIP_DB=1 mix test  # no Postgres: unit tests only (never in CI or before a release)
mix precommit                # compile --warnings-as-errors + format + credo --strict + dialyzer
```

Test database settings come from `PGHOST`, `PGUSER`, `PGPASSWORD`, `PGDATABASE`
(defaults: `localhost`, `postgres`, `postgres`, `phoenix_kit_agent_test`).

`phoenix_kit*` deps resolve from their pin in `mix.exs`. To run against a local
checkout, export `<APP>_PATH` (the dep's app name upper-cased plus `_PATH`, e.g.
`PHOENIX_KIT_PATH=../phoenix_kit`); `pk_dep/3` in `mix.exs` swaps the pin for a
`path:` dep at resolve time. Never commit a hand-edited `path:` tuple.

## Conventions

- `0 tests` is not a pass: a test run that excluded everything proves nothing.
- Do not edit `CHANGELOG.md` or `@version` in `mix.exs` in a pull request.
- Tables are PhoenixKit-style: UUIDv7 primary keys, module-owned migrations.
- Nothing of a chat — the user's text, a model answer, a tool result, a system
  prompt — may reach `Logger` (message, metadata or crash report): log the
  class of a failure only. `test/support/log_probe.ex` checks whole log events
  for it.
- Every text a person sees goes through `PhoenixKitAgent.Gettext`; the catalogues (`priv/gettext`: en, et, ru, uk, fr, de) are complete — a new msgid is translated in all of them (`test/phoenix_kit_agent/translations_test.exs` checks it). No new language is added.

## Review files

- **Review files** (same rule as `phoenix_kit` core). Where a review goes depends on what was reviewed:

  | What was reviewed | Where the review goes |
  |---|---|
  | One pull request | `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` |
  | A release (everything since the last release, before the next) | `dev_docs/release_reviews/{version}/{AGENT}_REVIEW.md` |
  | Anything else (direct commits, a batch of merges, a topic, a week) | `dev_docs/reviews/{YYYY-MM-DD}-{topic}/{AGENT}_REVIEW.md` |

- ⚠️ **`dev_docs/pull_requests/` holds pull requests only.** Every folder in it starts with a real PR number. A review of anything that is not one PR goes to `release_reviews/` or `reviews/`. A review of several PRs at once writes one file per PR there and its summary in `reviews/`.
- **Only `pull_requests/` has a `{year}/` level.** `release_reviews/` is by version (`1.2.0`, no `v`), `reviews/` by the day of the review and a topic (`2026-11-05-direct-commits`).
- **A release review is filed under the version it is for**, not under a date. The folder is made when the first review is written, and is used by every agent reviewing that release.
- **Each agent writes its own file** (`CLAUDE_REVIEW.md`, `CODEX_REVIEW.md`, `GEMINI_REVIEW.md`, …) and never edits another agent's. A second review of the same thing by the same agent is a new section in its own file, or a file with the date in its name (`CODEX_REVIEW_2026-11-21.md`). `FOLLOW_UP.md` beside the reviews records how each finding was resolved.
- **A review is written to its file, not only said in the chat.** A review that fixed things names the commits.
- **Severities:** `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`, `NITPICK`.
