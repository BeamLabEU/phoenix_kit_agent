# PhoenixKitAgent

An AI agent module for [PhoenixKit](https://github.com/BeamLabEU/phoenix_kit): a
personal assistant inside the application. Every user gets their own chats kept
in the database, can attach files to a message, and talks to a model that works
through prepared tools from the PhoenixKit API registry. The assistant sees and
does no more than the user can in their current session. Model calls, endpoints,
credentials, budget and the request journal come from
[`phoenix_kit_ai`](https://github.com/BeamLabEU/phoenix_kit_ai).

**Status: under development.** So far: the `PhoenixKit.Module` registration
(module key `agent`) and the enable/disable switch, the module's tables (own
migration chain, run by `mix phoenix_kit.update`), the permissions `agent` and
`agent.manage`, the module defaults under Settings → AI Agent, a hidden Storage
library for attachments and the cleanup when a user is deleted; the chats and
their messages (`PhoenixKitAgent.Conversations` — session-bound, owner-only,
with a PubSub topic per chat) and the turn loop (`PhoenixKitAgent.Turns` —
locks, rounds of model and tool calls over the session's own tools, stop and
deadline), the writes the user confirms in the chat
(`PhoenixKitAgent.Confirmations`, below), the per-user settings
(`PhoenixKitAgent.UserConfig` — the user's own value, else the module default:
the three models — chat, pictures and speech, each with a site default and a
list of models users may choose themselves — the admin's prompt, the limits, the
on/off switch and the personal instructions, which the user edits in the panel's
"My assistant"), the system prompt put together in the order of priority
(`PhoenixKitAgent.Prompt`), Admin → AI Agent → Users, where an admin with
`agent.manage` sees every user's model, limits and spending and sets them
(with what the assistant can use now — on Settings → AI Agent for the
viewer's session, in the user's form by the user's roles), the
spending and turn limits (`PhoenixKitAgent.Limits` — checked before each turn,
with a notice in the chat and notifications to the user and the watchers) and
Admin → AI Agent → Spending, what everyone spent today and this month, and the
attachments (`PhoenixKitAgent.Attachments` — files added to a chat, kept in the
hidden library and made readable for the model before the turn), and the chat
panel in the admin header (`PhoenixKitAgent.Web.Dock`).

## The chat panel

A user with the `agent` permission gets a button before the notifications bell
in the admin header (the module's header widget, `header_widgets/0`; no panel
while the module is off or the session is impersonated). It opens the list of
their chats — "New chat" on top, then the chats with the newest message first,
20 at a time and "More", each with its time and a "⋯" button that shows
"Rename" / "Archive" (Escape hides them again) — and the
panel on the right, about 400 px wide (it can be dragged wider), which narrows
the page; on a phone it takes the whole screen. The panel has the feed, the
input with a paper clip for files, "Stop", an indicator of what the assistant
is doing (thinking / calling a tool), and a "My assistant" button that opens the
user's own settings: three models, limits and instructions (below). "New chat" empties the panel; the chat is made with its
first message or file, and takes its title from that message (a first message
or file that is refused leaves no chat behind). A long chat opens at its end,
with "Earlier messages" above. Open or closed, the chosen chat and the width are
kept in the browser (`localStorage`) and come back after a navigation, a reload
or a lost connection (a running answer comes back with its indicator and
"Stop"); the text being written is never wiped by an update of the panel. The
indicator and "Stop" follow the chat's lock on the server, never the browser:
after a reconnect the panel shows the turn the lock holds then, and while it
shows one it reads the lock again every 5 s (`config :phoenix_kit_agent,
turn_check_ms:`), so a turn whose end never reached it is let go of, with the
messages it left.
Notices are shown in the user's language by their code.

The interface speaks English, Estonian, Russian, Ukrainian, French and German (`priv/gettext`; `mix gettext.extract --merge` after a change of a text).

What the panel shows of a chat: the user's messages, the model's answers as
markdown without anything that loads by itself — no `<img>` with an outside
address (a picture in an answer is its alt text), no raw HTML, every link
opening in a new tab with `rel="noopener noreferrer nofollow"` and its domain
written beside it (an address whose host is not plain ASCII is written as text,
not linked) — the notices, and each tool call folded to its summary (the
tool, the outcome, how many it found), never what the tool returned. A chat
whose turn was lost with its node (a restart) gets the notice "the answer was
interrupted" when it is opened, and is free again.

The panel works only in the connected mount of a session that is its user's
own and not borrowed: it reads the session reference and the impersonation
flag itself, and passes them with every call, so each one is checked against
the session's scope at that moment; the static render shows nothing of the
user. It does not log events (LiveView would log their parameters, the user's
text), and an exception in an event is caught and logged as its class only (a
crash report would carry the draft). The panel's classes come from the
module's sources (`css_sources/0`), and its browser hooks are runtime colocated
hooks, so the host bundles nothing for it; it needs core's admin layout with
header widgets and the dock column. The hooks are inline scripts. They carry
the host's Content-Security-Policy nonce (`config :phoenix_kit,
csp_nonce_assign_key:`, core's `guides/content-security-policy.md`); a host
with a policy that sets no nonce must allow `script-src 'unsafe-inline'`, or
the panel shows but does not remember its state, resize or send on Enter.

On a touch screen (`pointer: coarse`) the panel's buttons are at least 44 × 44
px. Enter sends and Shift+Enter breaks the line; on a touch screen without a
mouse (`(pointer: coarse) and (hover: none)`) Enter breaks the line and the
button sends. Ctrl+Enter and Cmd+Enter send on any screen. While an answer is
being written "Stop" stands where "Send" is, and a focus on "Send" moves to
the text (not on a touch screen without a mouse: it would bring the keyboard
back). A chat's "Rename" and "Archive" are behind its "⋯" at every width, so
on a desktop they take two clicks.

The panel starts 4rem from the top of the window, the height of core's header.
A host whose header has another height sets the CSS variable `--pk-agent-top`
on `:root` or `<body>` (`body { --pk-agent-top: 3rem }`). The header is taken to
stand at the top of the window: with something above a sticky header the panel,
and on a phone the list of chats, open over it until the page is scrolled. Under
such a header with a `backdrop-filter` the list opens below it instead, and can
end below a short window.
The message field grows with its text up to a quarter of the window's height;
in a low window (a phone on its side, say) the composer is tighter and its
files scroll in a small height, so "Send" stays in view. A phone's keyboard
makes the window low only where the browser resizes the layout viewport for it
(`interactive-widget=resizes-content` in the host's viewport meta tag).

A host that renders the widget (`PhoenixKitAgent.Web.Dock`) in a header of its
own, over a page given to the panel, can ask for a **compact panel**: with the
class `pk-agent-compact` on `<body>` the panel has no header bar, and its
title (the chat's), the "My assistant" button and the close button
stand in the widget, next to the button with the list of chats. The class may
be in the layout or be set and removed at any time (say, as a tablet turns):
`document.body.classList.toggle("pk-agent-compact", on)`; the server renders
nothing for it. The panel also tells the page when it starts and stops showing
a running answer, with a `pk-agent:turn` event on `window`:

```js
window.addEventListener("pk-agent:turn", (event) => {
  // event.detail.state: "start", or "done" (the answer shown ended, was
  // stopped or refused, or is no longer shown: another chat was opened, the
  // panel went away)
})
```

An answer is told apart by its turn: opening a chat whose own answer is being
written tells `done` for the last one and `start` for it. A reconnect waits for
the restored chat before reporting a change, so the same answer coming back
does not produce another `done` and `start`. A page that starts listening late
reads the state now from
`#pk-agent-turn[data-running]` (`"true"` / `"false"`; `data-turn` is the turn).

When the panel is closed the page gets a `pk-agent:close` event on `window`
(`event.detail` is empty), once per close: by the panel's close button or by
anything else that takes the class `pk-dock-open` off `<body>`
(`AdminDock.close/0`, a script of the host). A page that loads with the panel
closed gets none. Only a close by the button is remembered. A panel closed by a
script stays closed until it is opened again, the page is reloaded, or the
widget is mounted anew on the same page (another `live_session`, or a return
from pages without the widget): then it opens as it was remembered.

The tools called from the panel get the user's locale and the endpoint's URL as
their request context, and the client address only when the host's LiveView
socket passes `:peer_data` and `:x_headers` in its `connect_info`.

## Changes the user confirms

The assistant never writes on its own. It sees the write tools of a module only
when the module's box "Agent may act" is ticked in Settings → API (core's
setting `api_session_write_modules`, none by default; API keys do not read it),
and it opens nothing beyond what core lists for the session
(`Executor.visible_for/3` and `execute_as/5` with `allow: :all`). Core answers
such a call with a preview and holds it in a confirmation bound to the user;
the turn ends there — the model is not called again, so no answer can say the
change was made — and the chat shows a card:

  * core's preview of the change (its `operation_preview` component, read with
    the session through `PhoenixKit.API.Confirm.get_for_user/2`) and the
    arguments the model sent, as plain text;
  * "Run" runs it (`Executor.redeem_as/6`, with the same tool and arguments,
    under the rights of the session that clicks, checked again from the
    start); "Cancel the change" turns it down; once its time ran out
    (`api_user_confirm_ttl_seconds` of core), "Ask again" asks for the same
    change again, a new card. When the data changed since the preview, the
    card says so and a new card with the fresh preview follows.

At most one change of a round waits; a second one of the same answer is
refused to the model, and so is any other call of that answer after it (the
turn ends there). The same change asked for again while its card waits is
refused too: one card per change. This includes "Ask again" on an expired
card when a later turn has already proposed the same change. A click is
refused while a turn of the user or another click runs, and no message starts
a turn while a click runs, however
long it takes (the click keeps its lock fresh; a lock left by a node that went
down frees the user 30 s after its last keep). A click calls no model and
spends no turn of the limits; it runs in a task of the module's own
supervisor, not linked to the panel. A refusal before the change is made
(the session, the rights, the module's box, the tool's own check, the rate
limit) leaves the card waiting with its reason. What became of a card is a
notice with the same confirmation uuid (`confirmed`, `rejected`, `expired`,
`changed`, `failed`), and the model reads it in the next turn as a fixed phrase
of the module — "[confirmation] done: <tool>" in the user's language — never
the tool's result; a card with no outcome yet reads "[confirmation] waiting:
<tool>". `failed` means the handler failed after the confirmation was spent; a
confirmation spent by a click that was lost before it said so is taken as
done, and one core has deleted as run out. A card that stopped waiting with no
click to say so (it ran out, or its click was lost with its node) gets its
notice when the panel opens the chat and before a turn reads the history, so it
never reads as waiting; a card the user may no longer run (the right to its
tool is gone) keeps "Cancel the change". The module's prompt tells the model
that a write is a proposal that waits, never to be said done before such a
message, nor asked for again while it waits. A card still waiting is found
again when the panel is opened again, even one further back than the messages
the panel loads (it is shown above them); a borrowed session gets no panel and
no click.

## Attachments

A user adds png/jpg/webp/heic pictures, PDFs, xlsx/csv sheets and txt/md
files to their own chat. The content decides what a file is, not its name or
the type the browser claimed. A file is kept in the module's hidden Storage
library, in a folder named by the user's uuid: it is in no media picker or
browser, not even for a holder of `media.view_all`, and its bytes are reached
only through `PhoenixKitAgent.Attachments.url/3`, an expiring address minted
for the owner's own session. The size and the number of files per message come
from the user's settings (`max_attachment_mb`, `max_attachments_per_message`);
a user also has no more than 20 files waiting for a message in all their chats,
a failed one included, until they discard it. Discarding a file removes its bytes
from Storage unless another attachment uses them, and Storage is given a
neutral name for the file, not the user's. A text, CSV or Markdown file must be
UTF-8: one saved by Excel in a code page or as UTF-16 is refused with its own
reason (`unsupported_encoding`), and bytes that are not UTF-8 inside a file show
as U+FFFD.

Which types of file a chat takes is a setting, `agent_attachment_types`
(Settings → AI Agent → "Types of file in chats"): a list of `png`, `jpg`,
`webp`, `heic`, `pdf`, `xlsx`, `csv`, `txt`, `md`. Unset, it is all of them, as
before; a site that wants only pictures keeps the first four. The server holds
the list, on the content's type, in `Attachments.add/4` (`type_not_allowed`;
the Telegram bridge's pictures too, refused before the download by the type
Telegram gives them — a photo is a `jpg` — and with no picture type on the list
the bot's help no longer offers pictures) and again when a message is sent with a
file added before the list was narrowed (`Turns.start/6`: `type_not_allowed`,
and the user discards the file); the file input of the chat panel only mirrors
it, and the refusal names the types the site takes. To take no file at all, set
the attachments per message to 0.

Before the turn a task makes each file readable, and the row goes from
`pending` to `ready` (or `failed`, with a code in `error`): a PDF gives its
text; a PDF with no text (a scan) and a picture are shown to a model known to
take images as pixels, shrunk to 1600 px, in the message they came with only;
for any other model the vision model (setting `agent_vision_endpoint_uuid`)
describes them once and the description is kept in the history; a sheet
becomes CSV text, the first rows of each sheet; a text file is read as it is.
All of it is cut to a size (`config :phoenix_kit_agent, attachment_limits:
[…]`, see `PhoenixKitAgent.Attachments.Bounds`), between rows where there are
rows, and the sheets of a workbook share that size, so one large sheet does not
push the others out. A text that holds less than its file ends with a line the
model reads, such as `[... the sheet continues: 1240 of 1300 rows not shown in
full]` or `[... the workbook continues: 2 more sheets not shown: Q3, Q4]`, so it
does not take part of the data for all of it; the attachments of one message
share `agent_history_chars` between them, and one cut to its share there says
so too.

How a picture reaches the model (decided 2026-10-20; a user's own picture
model, below, takes precedence):

  * A model known to take images (`PhoenixKitAI.Capabilities`: the
    provider's catalogue, or what an admin declared on the endpoint) is
    sent the pixels in the picture's own turn only; later turns carry a line
    that names the file and the assistant's own earlier answer, not a second
    (paid) description.
  * A model whose abilities are not known (a provider without a catalogue
    and nothing declared on the endpoint) is taken for a blind one: the vision model
    describes the picture. With no vision model set, `Attachments.add/4`
    refuses a picture at once (`no_vision_model`), before anything is stored;
    a scan, known to be one only once it is read, fails with the same code.
    Pixels are never sent on a guess, also not when the model changes between
    the upload and the send: the turn then calls no model, the files go back
    to wait for a message, and the notice `pictures_not_seen` says to attach
    them again (to be described).
  * When the first model call of a turn that carries pictures is refused by
    the provider as a request it does not take (`api_error` 400, 413, 415 or
    422), the files are taken off the message, the notice says so, and they
    wait to be sent again. A missing model (404) or a failure of the provider
    (5xx) says nothing of the pictures: the files stay with the message.
  * A description is paid, so right before it the AI module must be on and
    the session that added the file must still be one that may use the
    assistant (else the file fails as `ai_disabled`, `session_gone` or
    `forbidden`, and nothing is called); one user's descriptions are made one
    at a time (a `:global` lock per user), each checked against the limits
    with the cost of the one before already in the journal.

A JPEG for a model has its metadata removed (EXIF with the time and place of a
photo, XMP, IPTC, comments; `Attachments.Jpeg`). A workbook is never opened by
trusting the sizes its zip declares: its parts are inflated by the module
(`Attachments.Unzip`) against one budget, and the file is `too_large` when the
budget is spent. A worker that is killed for its deadline or its heap leaves
nothing in the temporary directory: the copy of the file lives in a private
directory (`Attachments.Work`) that the supervising process removes, and what
is still left after a node crash is swept at start-up and when a new one is
made. At most `concurrent_jobs` files (8) are processed at the same time on a
node, of them at most `jobs_per_user` (3) one user's; the others wait for a
place, in turn, up to `queue_wait_ms` (30 s), with at most `queued_jobs` (64)
waiting on the node, and are refused as `unavailable` after that
(`Attachments.Slots`). The limits are read at each decision. A workbook is
unpacked within `sheet_unzipped_bytes` (40 MB), and a job holds its parts twice,
so the binary memory a busy node may use for workbooks is about
`concurrent_jobs × 2 × 40 MB`. A row that is still `pending` after the wait and
the processing deadline (the node restarted) is read as `failed`/`timeout`.

The `path` of an upload given to `Attachments.add/4` is trusted: it must be the
file that core's `ResumableUpload.consume/3` returns for an upload of the chat
panel (the file assembled from the chunks in core's resumable directory, or
LiveView's own temporary file where an admin turned chunked uploads off), never
a value from the client.

The chat panel's file input is core's upload manager: files are sent in chunks
that the server keeps (so a lost connection or a reload goes on from where the
file stopped), with a pause, retry and cancel for each file. It needs core's
`UploadManager` and `ResumableUpload`, which `phoenix_kit` carries (3.15.0 or later is required).

PDF processing needs poppler (`pdfinfo`, `pdftotext`, `pdftoppm`) and pictures
need ImageMagick (`convert`, `identify`) on the host; without them such a file
fails with `pdf_tools_missing` / `image_tools_missing`, nothing else breaks.

## Telegram

The assistant can answer private chats linked to the website's Telegram bot.
Configure the website notification bot in PhoenixKit's Telegram integration,
and let the agent coordinate polling with core's account-linking flow:

```elixir
config :phoenix_kit,
  telegram_updates_reader: {PhoenixKitAgent.Telegram.Reader, :holds?, []}
```

The bot must have no webhook. Enable **Settings → AI Agent → Answer in Telegram**
(`agent_telegram_enabled`, off by default). Grant the user's role both `agent`
and `agent.telegram`; the Telegram permission is opt-in, including for Admins.
The user links their private chat under **Profile → Telegram**, then writes to
the bot. `/help` explains what it accepts; `/new` starts a new conversation.

Telegram uses the user's own model, instructions, limits and spending, with
their default role's rights. Changes allowed by core's `api_session_write_modules`
setting wait for confirmation: the bot shows a preview and ✅ / ❌ buttons, and
only a confirmation carries out the change. The same conversation and its
confirmation cards are also available in the site's chat panel.

The link and rights are checked again after a model call or speech recognition,
and before each outgoing answer part, confirmation card and retry. If the chat
was unlinked or linked to someone else, pending private text is withheld.
Forwarded messages, group chats and edited messages do not start turns.

## Pictures from Telegram

A photo, or a jpeg, png or webp sent as a file, in the private chat of a linked
person is added to their Telegram conversation as a picture is added in the
panel (same limits, same storage; the model sees it, or the vision model
describes it, or — with neither — the person is told that pictures cannot be
read). The caption is the question; without one the bot asks "What is in this
picture?". The pictures of one album (several photos sent together) are one
question: one answer. PDFs and sheets are not taken from Telegram.

## Voice

With a **speech recognition model** chosen on Settings → AI Agent (any
`phoenix_kit_ai` endpoint whose model takes audio, for example Gemini Flash;
none chosen = voice is off) and a `phoenix_kit_ai` that has `transcribe/3`
(feature-detected), people can speak instead of typing:

  * **Telegram.** A voice message or an audio file in the private chat of a
    linked person is written down; the bot sends "🎙 Recognised: …" and then
    answers the words exactly as it would a typed message (the same queue of
    the chat, the same 👀 / 👍 / 🤷). A recording of more than two minutes or ten
    megabytes, one from a chat that may not use the assistant in Telegram, or
    one the model finds no speech in is refused with a text, and no turn is
    started. The file is downloaded only after those checks, through core's
    `PhoenixKit.Integrations.Telegram.download_file/3`.
  * **The chat panel.** A microphone (core's `<.audio_recorder>`) sits next to
    the composer, when the core has it. The recording is written down and the
    words are put into the composer, to be edited and sent by the person.

A recognition is the user's own call: it passes `user_uuid:`, `source: "agent"`
and the task `agent.speech`, so it is in the AI journal and counts in the
person's spending; it is refused before it is paid for a user over a money
limit (the day's turn limit counts turns, which a recognition is not, but is
checked as a turn is). The words and the audio are neither kept nor logged.

## Limits

Per user, the user's own value else the module default (Settings → AI Agent):
money per day and per month and turns per day. Money is what the AI request
journal of `phoenix_kit_ai` recorded for the user's assistant calls
(`metadata.source = "agent"`, attachment descriptions included). The journal
holds dollars; the module counts them as whole micro-dollars (`$1 = 1_000_000`),
each day's and month's sum rounded half up once; a turn is one message the user
sent. The day and the month are those of the site time zone. Money counts only on an endpoint
whose calls get a cost in the journal (`PhoenixKitAI.reports_cost?/1`: the
provider reports it, as OpenRouter does, or `phoenix_kit_ai` prices the model
from the operator's catalogue, a manual price on the endpoint or Anthropic's
list price); on another only the turn limit applies, and the admin pages say
so. A picture's description is held to the money limits of the **vision**
endpoint it is paid on, not of the chat endpoint, and `phoenix_kit_ai` prices a
description like a chat call, from the same sources: when nothing prices the
vision endpoint's model, the money limits do not cover descriptions at all
(only the turn limit and the `phoenix_kit_ai` budget stop them): such an
endpoint has no cost to count.

The limits are checked when a turn starts; a turn that started under them runs
to its end. A limit used up refuses the turn with a notice in the chat (one per
chat, limit and period, however often the user tries again). Money counts every
journal row with a cost, a failed call's included. The
user is told in the app at 80 % of a limit and when it is reached; the
watchers (setting `agent_limit_watchers`, empty meaning every Owner, plus the
user's own `notify_user_uuids`) get a notification of type `agent_limit` when
the user's `notify_on_limit` is on, at most once per limit and period; with
`notify_on_limit` switched on later in a period, the watchers still hear of
that period. A refusal of the `phoenix_kit_ai` budget is told by
`phoenix_kit_ai` itself, to its watchers and to the module's (below); the
chat says the budget is used up.

## The AI task guard

The module declares three AI tasks of `phoenix_kit_ai` (`ai_tasks/0`):
`agent.chat` (the calls of a turn; needs tools), `agent.attachment` (a
picture described by the vision model; needs images in) and `agent.speech` (a
recording written down; needs audio in). All are private
(the reasons of their flags and blocks are shown only to holders of
`ai.manage`), share the block group `free_text` with the AI Playground, and
have no per-user limits in the guard (`user_limits: false`): the module's
own limits above stay the per-user ones; the guard adds only limits of the
task. Its watchers are `agent_limit_watchers` and, with `notify_on_limit`,
the user's `notify_user_uuids`, never the user.

  * A turn is admitted once, after the module's limits
    (`PhoenixKitAI.Guard.admit/4`); its calls carry the admission, so a turn
    that started runs to its end. A blocked user, or a task over its limit,
    gets a notice in the chat (`task_blocked`, `task_limit_exceeded`) and
    nothing is sent or stored.
  * A model the guard refuses is a notice of its own (`model_unfit`,
    `model_unverified`, `no_provider_for_params`).
  * When the task flags off-purpose requests (its guard mode), the system
    prompt carries the guard's instruction and the marker
    `⟦off_purpose: <reason>⟧`, above the admin's and the user's
    instructions. The turn cuts the marker off the end of an answer before
    it is stored and reports it, once per turn; a marker anywhere else, or in
    a tool's result, flags nothing. With `agent_capture_ai_content` on, the
    AI journal keeps the model's answer as it came, marker and reason
    included: the reason is then seen wherever the journal is, by every
    holder of `ai` (`/admin/ai/usage`), not only by `ai.manage`. The chat
    message itself never has it.
  * Settings → AI Agent and AI Agent → Users refuse a newly chosen model that
    does not fit its task (`PhoenixKitAI.Tasks.check_selection/2`), or that
    nobody knows to fit until an admin marks what it can do on its endpoint.
  * AI Agent → Users shows who is blocked (the reason only to `ai.manage`)
    and lets a holder of `agent.manage` lift another person's block (never
    their own, never an Owner's unless they are an Owner).

"Stop" and the turn deadline ask the turn to stop between its steps, so a model
call under way finishes and its cost reaches the journal; a turn still running
after the grace period (`config :phoenix_kit_agent, turn_stop_grace_ms:`,
default 30 000) is killed. With several nodes, a "Stop" made on a node the turn
does not run on goes over PubSub (topic `agent:turn:<turn_ref>`, the message
carries the turn ref only) to the node that runs it, which stops it the same
way; who may stop is checked where "Stop" was pressed. No answer comes back but
the turn's end: when it has not come within the grace period and one more check
of the lock (`turn_check_ms`, default 5 000), the panel says the answer has not
stopped and offers "Stop" again — the request may have been lost, or the turn
was lost with its node (its lock then frees the chat when it expires).

## Configuration

```elixir
# Optional: text the host adds to the assistant's system prompt (what an order
# is, the statuses, the language of the answer). `Mod.fun(%{user_uuid:, locale:})`
# when exported with one argument, else `Mod.fun()`; returns a string or nil.
# An exception or a result that is not a string skips the addendum.
config :phoenix_kit_agent, prompt_addendum: {MyApp.Agent, :prompt}

# Optional: what the host says of the page the chat panel is open on (the
# number of the order shown there, say). `Mod.fun(path, scope)` — the page's
# path and the scope of the user's browser session (the role it acts as) — or
# `Mod.fun(path, scope, turn)` when it is exported with three arguments, also
# when both are exported: `turn` is `%{turn_ref:, conversation_uuid:}`, and a tool
# the turn calls gets the same ref as `ctx.request_id`, so a host can tell which
# page a call was asked from (a write the user confirms: see below);
# returns a string (cut to 200 characters, on one line) or nil, and tells only
# what that scope may see. An exception or a result that is not a string skips
# it; the log names the reason only, never the path or the text. It is called
# as the turn starts, in the panel's process and under the turn's locks, with
# no timeout: keep it fast.
config :phoenix_kit_agent, page_context: {MyApp.Agent, :page_context}
```

The `turn_ref` is the `request_id` of the turn's own calls, a write's preview (dry
run) included. A write the user confirms, and "Ask again", run later under the
click's own `request_id`; the confirmed write has `ctx.confirmation_uuid`, and
leads back to the turn: the chat's `tool` message with that `confirmation_uuid`
names its `assistant_message_uuid`, and that message has the `turn_ref`. No
message of the turn is stored yet when `page_context` is called.

The system prompt of a turn is, in this order: the module's prompt (Settings →
AI Agent) and the module's fixed rule for writes, the host's addendum, the admin's prompt for the user, the user's
personal instructions (marked as ranking below the rest), and the context of the
session — the user's name, the role the session acts as, the locale, the date
(not the time, so the prompt stays cacheable) in the site time zone, the path of
the page the panel is open on and what the host's `page_context` says of it.

The admin pages check every event against the scope of the browser session
as it is now — the role it acts as, a logout — not the user's default role. An
Owner's assistant settings are changed by an Owner only, and a settings form
opened before another admin's save does not overwrite it.

Settings → AI Agent sets the module defaults: the default model, the vision
model and the speech recognition model (among the `phoenix_kit_ai` endpoints
that chat; the default's list marks the models without tools, the vision model's
the ones that take no pictures, the speech model's the ones that take no audio),
the per-user limits, the limits of one turn, the module's prompt (its change is
recorded in the Activity log by field name, never its text) and who is told
about limits (none chosen: every Owner). A user without a model of their own,
while no default is chosen, is refused every turn with a text that says where
the model is chosen.

Each of the three models — chat, pictures, speech — is a default that a user's
own model of the same task replaces for that user (`vision_endpoint_uuid` and
`speech_endpoint_uuid` next to the chat model's `endpoint_uuid` on the user's
row; empty means the default). A user's own picture model, when it can be
used, describes every picture of his, also when his chat model could see it
itself; his own speech model writes down his voice messages and his microphone.
An own model that was deleted, switched off or lost its credentials is left
for the default. The administrator sets any of the three for any user; a user
may only choose among the endpoints the administrator listed for that
(`agent_selectable_endpoint_uuids`, empty until filled), and only one that fits
the task (`PhoenixKitAgent.UserConfig.put_personal_models/3`).

On Settings → AI Agent the models card is titled as the defaults for everyone
and says of each that a user's own choice replaces it; the same card holds the
list of the models users may choose themselves. On Users → Configure each of the
three fields offers "Default: <name>" and every endpoint that chats (the ones
known not to fit the task marked), and says what is in effect for that user: his
own model, the default, the default because his own cannot be used, or an own
model outside the list.
Where a model reports no price for a kind of call, money is not counted for it
and only the turn limit applies: the administrator's list of models and the Users
form say so ("money is not counted") per task. The user's own panel does not.

In the chat panel the button that opened the personal instructions opens "My
assistant": the user's three models (a choice among the models the administrator
listed, or read-only with the model in effect while none is listed), his limits
read-only, and his instructions. A saved speech model shows or hides the
microphone at once.

The Settings page has two settings only an Owner can change. One is
`agent_capture_ai_content`: when on, the bodies of the assistant's requests are
written to the AI request journal and every holder of the `ai` permission reads
them on `/admin/ai/usage`. The other is the retention period, below.

## Keeping chats

By default the module keeps every chat for ever, and deletes nothing. A site
can set `agent_retention_days` (Settings → AI Agent → "Keeping chats", whole
days from 1 to 3650; empty is the default) to have them deleted for good:

  * a chat whose last message is older than that (a chat with no message
    counts from the day it was made), whatever its status, archived included;
  * a chat the user deleted ("Delete" only hides a chat), at the next run and
    whatever its age.

With each chat go its messages and attachment rows, and the Storage files of its
attachments from the hidden library, unless another row still uses the file
(`PhoenixKitAgent.Retention`). A user whose turn or confirmation click holds its
lock keeps their chats for the next run. The purge also skips a user whose lock
is being acquired by another transaction. The job is
`PhoenixKitAgent.RetentionWorker`, in core's `default` queue, scheduled once
a night (03:43) by the module's `oban_crons/0`, which
core writes into the host's crontab on `mix phoenix_kit.update`. It runs
whether or not the module is switched on, and does nothing while the period
is empty. An unreadable stored value is read as empty, never as a short period.
A run that deleted something is recorded in the Activity log as
`agent.retention_purged`: the period and the counts of chats, messages,
attachment rows and files (and the files the sweep below deleted), never a
title, a text or a file name. Not covered: the AI request journal, which
`phoenix_kit_ai` keeps by its own retention and which, with
`agent_capture_ai_content` on, holds the text of requests.

Saving a period deletes nothing at once. Only an Owner changes it, because it
makes the job delete data for good; anyone with `agent.manage` sees it. While
an Owner types, the page says how many chats the typed value would delete at the
next run, before it is saved.

A file whose release did not happen after its rows went (the job or the node
stopped, or Storage or the database refused the delete) is not forgotten: each
run ends with a sweep that deletes the files of the hidden library that no
attachment row refers to and that are more than a day old, the same way as the
rest.

The sweep does not cover an S3 outage. Core's Storage deletes a file's row first
and the bucket objects after; if the bucket refuses, it only logs a warning and
still reports success. The row is then gone and nothing in this module can tell
that the bytes remain: they stay in the bucket until Storage keeps and retries
the keys it failed to delete. The only trace is Storage's own log warning.

The job allows one run at a time (an Oban `unique` that also covers a job still
`executing`): a host without Oban's Lifeline plugin should add it, or a job
orphaned in `executing` would block the nights after it.

## Installation

```elixir
def deps do
  [
    {:phoenix_kit_agent, "~> 0.5"}
  ]
end
```

The module requires `phoenix_kit_ai` to be enabled (`required_modules/0` is
`["ai"]`) and is switched on in Admin > Modules; it is off by default
(setting `agent_enabled`).

It needs `phoenix_kit` 3.15.0 or later (the chat panel's upload manager, the
linked Telegram chat as an actor, the page's Content-Security-Policy nonces)
with its migrations run up to
V223 (`mix phoenix_kit.update`), which keeps the AI journal's cost in dollars (`cost`):
before V223 every limit check fails on the missing column, and so does every
turn.

The nightly chat retention is an Oban cron of the module: after adding or
updating the module run `mix phoenix_kit.update` so the host's crontab has it.

## Development

```bash
mix deps.get
mix test              # needs a local PostgreSQL; see test/test_helper.exs
mix precommit         # compile --warnings-as-errors + format + credo --strict + dialyzer
```

## License

MIT, see [LICENSE](LICENSE).
