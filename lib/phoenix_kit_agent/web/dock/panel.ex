defmodule PhoenixKitAgent.Web.Dock.Panel do
  @moduledoc """
  The markup of the chat panel (`PhoenixKitAgent.Web.Dock`) and its browser
  hooks: the button with the list of chats, and the panel with the feed, the
  indicator and the composer. The LiveView holds the state and the events;
  this module only draws them.

  The hooks are runtime colocated hooks (the host bundles nothing for them),
  and live here because a colocated hook is named after the module that
  renders the element using it. They run from inline `<script>` elements,
  which carry the host's Content-Security-Policy nonce
  (`PhoenixKitWeb.CSP.nonce/1`; none is rendered when the host configured
  none). Without them the panel shows, but forgets its state, does not
  resize, and Enter does not send:

    * `.DockState` — keeps the panel open or closed, the chosen chat and the
      width in `localStorage`, and tells the LiveView on mount and when it
      joins again after a lost connection (`restore`): a re-join mounts the
      LiveView afresh, while the hook's element stays and gets no `mounted`.
      Tells the host page when the panel is closed, by its button or by
      anything else that takes `pk-dock-open` off `<body>`: a
      `pk-agent:close` event on `window`, once per close;
    * `.Feed` — keeps the feed scrolled to its end while the user is there,
      also after a live navigation moves the view (it is hidden until pinned);
    * `.Composer` — Enter sends (Shift+Enter breaks the line), but on a touch
      screen without a mouse (`(pointer: coarse) and (hover: none)`, asked at
      each key) Enter breaks the line and the button sends; Ctrl+Enter and
      Cmd+Enter send everywhere. The page's path goes with the form, the text
      is cleared once the turn started (`pk-agent:sent`), and the words of a
      recording join what is typed (`pk-agent:dictated`). The textarea is
      `phx-update="ignore"`: the browser owns the draft, so a re-render (a
      file uploading, a message arriving) never wipes it. It grows with its
      text up to its `max-h-*`: by `field-sizing: content`, else (a browser
      without it) by a height the hook sets;
    * `.Waiting` — the indicator gives up after the deadline of a turn and
      its grace period, counted again for each turn (`data-turn`) and after a
      lost connection is found again (`reconnected`);
    * `.Turn` — tells the host page when the panel starts and stops showing
      a running turn: a `pk-agent:turn` event on `window` with
      `detail.state` `"start"` or `"done"`. A turn is told apart by its ref
      (`data-turn`): `done` when the turn shown ended, was stopped or refused,
      or is no longer shown (another chat opened, the panel gone); opening a
      chat whose own turn runs is `done` for the last one and `start` for it.
      `#pk-agent-turn[data-running]` is the state now, for a late listener.

  With the class `pk-agent-compact` on `<body>` (set or removed by the host at
  any time) the panel has no header of its own: its title, the personal
  instructions button and the close button stand next to the button with the
  list of chats, in the host's header where the widget is. Under
  `(pointer: coarse)` the panel's buttons are at least 44 px both ways. When
  "Send" gives its place to "Stop", focus on it moves to the text (not on a
  touch screen without a mouse, where that would bring the keyboard back).

  The panel starts under a header as high as core's; a host whose header has
  another height sets the CSS variable `--pk-agent-top` (`4rem` when unset).
  In a low window (`max-height: 30rem`: a phone on its side, say) the composer
  is tighter and its files scroll in a small height, so that "Send" stays in
  view. A phone's keyboard makes the window low only where the browser resizes
  the layout viewport for it (`interactive-widget=resizes-content`).
  """

  use Phoenix.Component
  use Gettext, backend: PhoenixKitAgent.Gettext

  import PhoenixKitWeb.Components.Core.Icon, only: [icon: 1]
  import PhoenixKitWeb.Components.Core.Input, only: [input: 1]
  import PhoenixKitWeb.Components.Core.UploadManager, only: [upload_manager: 1]
  import PhoenixKitWeb.Components.Core.Textarea, only: [textarea: 1]
  import PhoenixKitAgent.Web.Dock.Components

  alias Phoenix.LiveView.JS
  alias PhoenixKitAgent.Web.Dock.{MyAssistant, Texts}
  alias PhoenixKitWeb.Components.AdminDock

  @doc "The button, the list of chats and the panel."
  attr(:user_uuid, :string, required: true)
  attr(:chats, :list, required: true)
  attr(:next_cursor, :any, required: true)
  attr(:renaming, :string, default: nil)
  attr(:conversation, :any, required: true)
  attr(:messages, :any, required: true, doc: "the `:messages` stream")

  attr(:pinned, :list,
    default: [],
    doc: "the waiting cards of the chat older than the page in the feed"
  )

  attr(:earlier?, :boolean, required: true)
  attr(:activity, :any, required: true)
  attr(:timeout_ms, :integer, required: true)
  attr(:turn_ref, :string, default: nil)
  attr(:restored, :integer, default: 0, doc: "how many times the browser restored the panel")
  attr(:error, :string, default: nil)
  attr(:instructions_form, :any, default: nil)

  attr(:my_assistant, :any,
    default: nil,
    doc: "what `Dock.MyAssistant` shows, while the settings region is open"
  )

  attr(:unsent, :list, required: true)
  attr(:upload, :any, required: true, doc: "`@uploads.files`")
  attr(:speech?, :boolean, default: false, doc: "whether the composer has a microphone")
  attr(:transcribing?, :boolean, default: false, doc: "whether a clip is being written down")

  def dock(assigns) do
    ~H"""
    <div
      id="pk-agent-dock"
      phx-hook=".DockState"
      data-storage-key={"pk-agent-dock:" <> @user_uuid}
      class="flex items-center [.pk-agent-compact_&]:flex-1 [.pk-agent-compact_&]:min-w-0 [.pk-agent-compact_&]:gap-1"
    >
      <.hooks />
      <span
        id="pk-agent-turn"
        phx-hook=".Turn"
        data-running={to_string(!!@turn_ref)}
        data-turn={@turn_ref}
        data-restored={@restored}
        hidden
      >
      </span>
      <%!-- The panel's header, in the host's header: shown only with `pk-agent-compact` on <body> --%>
      <h2
        id="pk-agent-bar-title"
        class="hidden [.pk-dock-open.pk-agent-compact_&]:block flex-1 min-w-0 truncate text-sm font-semibold"
      >
        {if @conversation, do: chat_title(@conversation), else: gettext("AI assistant")}
      </h2>
      <.chat_list
        chats={@chats}
        next_cursor={@next_cursor}
        renaming={@renaming}
        current={@conversation && @conversation.uuid}
      />
      <.header_buttons
        id_prefix="pk-agent-bar-"
        instructions?={!!@instructions_form}
        class="hidden [.pk-dock-open.pk-agent-compact_&]:inline-flex"
      />

      <%!-- The panel: over the dock column from lg up, the whole screen below --%>
      <%!-- Focusable, so that choosing a chat moves the focus here and the
           list (open while it has the focus) closes --%>
      <section
        id="pk-agent-panel"
        tabindex="-1"
        data-conversation={@conversation && @conversation.uuid}
        data-restored={@restored}
        aria-label={gettext("AI assistant")}
        class={[
          "hidden [.pk-dock-open_&]:flex flex-col outline-none",
          "fixed top-[var(--pk-agent-top,4rem)] bottom-0 right-0 z-40 w-[var(--pk-dock-width,25rem)]",
          "max-lg:left-0 max-lg:w-auto",
          "bg-base-100 border-l border-base-300 max-lg:border-l-0"
        ]}
      >
        <div
          data-pk-agent-resize
          class="hidden lg:block absolute left-0 top-0 bottom-0 w-1.5 -ml-0.5 cursor-col-resize touch-none hover:bg-primary/20 transition-colors"
          aria-hidden="true"
        >
        </div>

        <header class="flex items-center gap-2 border-b border-base-300 px-3 py-2 [.pk-dock-open.pk-agent-compact_&]:hidden">
          <.icon name="hero-sparkles" class="w-4 h-4 shrink-0 text-primary" />
          <h2 class="flex-1 truncate text-sm font-semibold">
            {if @conversation, do: chat_title(@conversation), else: gettext("AI assistant")}
          </h2>
          <.header_buttons id_prefix="pk-agent-" instructions?={!!@instructions_form} />
        </header>

        <%!-- The settings region: capped, so that it never pushes the chat out;
             it scrolls inside, and shrinks before the composer is pushed out --%>
        <div
          :if={@instructions_form}
          id="pk-agent-settings"
          class="max-h-[60dvh] shrink overflow-y-auto overscroll-contain"
        >
          <MyAssistant.my_assistant :if={@my_assistant} data={@my_assistant} />
          <.form
            for={@instructions_form}
            id="pk-agent-instructions-form"
            phx-submit="save_instructions"
            class="border-b border-base-300 p-3 space-y-2"
          >
            <h3 class="text-sm font-semibold">{gettext("Personal instructions")}</h3>
            <p class="text-xs opacity-70">
              {gettext(
                "How the assistant should answer you. It follows the site's own rules first."
              )}
            </p>
            <.textarea
              field={@instructions_form[:personal_instructions]}
              rows="4"
              maxlength="4000"
              class="textarea-sm text-sm"
            />
            <div class="flex justify-end">
              <button type="submit" class="btn btn-primary btn-xs pointer-coarse:min-h-11 pointer-coarse:min-w-11">{gettext("Save")}</button>
            </div>
          </.form>
        </div>

        <div
          :if={@error}
          id="pk-agent-dock-error"
          role="alert"
          class="alert alert-soft alert-error m-3 mb-0 py-2 text-xs"
        >
          <.icon name="hero-exclamation-circle" class="w-4 h-4" />
          <span class="flex-1">{@error}</span>
          <button
            type="button"
            phx-click="dismiss_error"
            class="btn btn-ghost btn-xs btn-circle pointer-coarse:min-h-11 pointer-coarse:min-w-11"
            aria-label={gettext("Close")}
          >
            <.icon name="hero-x-mark" class="w-3.5 h-3.5" />
          </button>
        </div>

        <%!-- `style` belongs to `.Feed` (it hides the feed while it is being pinned to the end) --%>
        <div
          class="flex-1 min-h-0 overflow-y-auto px-3 py-3"
          id="pk-agent-feed-scroll"
          phx-hook=".Feed"
          phx-mounted={JS.ignore_attributes(["style"])}
          data-conversation={@conversation && @conversation.uuid}
          data-restored={@restored}
        >
          <div id="pk-agent-feed-content">
            <div :if={@earlier?} class="pb-3 text-center">
              <button
                id="pk-agent-earlier"
                type="button"
                phx-click="load_earlier"
                class="btn btn-ghost btn-xs pointer-coarse:min-h-11 pointer-coarse:min-w-11"
              >
                {gettext("Earlier messages")}
              </button>
            </div>
            <div :if={@pinned != []} id="pk-agent-pinned" class="space-y-3 pb-3">
              <.feed_message :for={message <- @pinned} id={"pk-agent-pinned-" <> message.uuid} message={message} />
            </div>
            <div id="pk-agent-feed" phx-update="stream" class="space-y-3">
              <div id="pk-agent-feed-empty" class="hidden only:block py-8 text-center text-xs opacity-60">
                {gettext("Ask about anything you can see in the system.")}
              </div>
              <.feed_message :for={{dom_id, message} <- @messages} id={dom_id} message={message} />
            </div>
          </div>
        </div>

        <div
          :if={@activity}
          id="pk-agent-waiting"
          phx-hook=".Waiting"
          phx-mounted={JS.ignore_attributes(["data-timed-out"])}
          data-timeout-ms={@timeout_ms}
          data-turn={@turn_ref}
          data-activity={activity_key(@activity)}
          class="group flex items-center gap-2 px-4 pb-2 text-xs opacity-70"
        >
          <span class="loading loading-dots loading-xs group-data-[timed-out=true]:hidden"></span>
          <span class="group-data-[timed-out=true]:hidden">{activity_text(@activity)}</span>
          <span class="hidden group-data-[timed-out=true]:inline text-warning">
            {gettext("No answer has come. Open the chat again to see where it stands.")}
          </span>
        </div>

        <.composer
          upload={@upload}
          user_uuid={@user_uuid}
          unsent={@unsent}
          turn_ref={@turn_ref}
          activity={@activity}
          speech?={@speech?}
          transcribing?={@transcribing?}
        />
      </section>
    </div>
    """
  end

  # The button of the user's settings (the models, the limits, the personal
  # instructions) and the close buttons: in the panel's header, and
  # again in the host's header for `pk-agent-compact` (one of them is shown).
  attr(:id_prefix, :string, required: true)
  attr(:instructions?, :boolean, required: true)
  attr(:class, :any, default: nil)

  defp header_buttons(assigns) do
    ~H"""
    <button
      id={@id_prefix <> "instructions-toggle"}
      type="button"
      phx-click="toggle_instructions"
      class={[
        "btn btn-ghost btn-xs btn-circle pointer-coarse:min-h-11 pointer-coarse:min-w-11",
        @instructions? && "btn-active",
        @class
      ]}
      aria-label={gettext("My assistant")}
      title={gettext("My assistant")}
    >
      <.icon name="hero-adjustments-horizontal" class="w-4 h-4" />
    </button>
    <button
      id={@id_prefix <> "close"}
      type="button"
      data-pk-agent-close
      phx-click={AdminDock.close() |> JS.push("panel_closed")}
      class={["btn btn-ghost btn-xs btn-circle pointer-coarse:min-h-11 pointer-coarse:min-w-11", @class]}
      aria-label={gettext("Close")}
      title={gettext("Close")}
    >
      <.icon name="hero-x-mark" class="w-4 h-4" />
    </button>
    """
  end

  attr(:chats, :list, required: true)
  attr(:next_cursor, :any, required: true)
  attr(:renaming, :string, default: nil)
  attr(:current, :string, default: nil)

  defp chat_list(assigns) do
    ~H"""
    <div class="dropdown dropdown-end">
      <%!-- Not a <button>: Safari does not focus a clicked one, so the
           focus-based dropdown would never open (core's bell does the same) --%>
      <div
        id="pk-agent-dock-button"
        role="button"
        tabindex="0"
        phx-click="refresh_chats"
        class="btn btn-ghost btn-circle pointer-coarse:min-h-11 pointer-coarse:min-w-11"
        aria-label={gettext("AI assistant")}
        title={gettext("AI assistant")}
      >
        <.icon name="hero-sparkles" class="w-5 h-5" />
      </div>
      <%!-- Escape here too: Safari does not focus a clicked "⋯", the list gets the focus.
           On a narrow window the list is laid out from the window's edges, not from its
           button, which may stand anywhere in a host's header, and starts where the panel
           does. The top is given: without one a fixed child of a stuck sticky header is
           laid out where the header would be unstuck. `fixed!`, as before daisyUI 5.3
           `.dropdown .dropdown-content` outweighs a single class --%>
      <div
        id="pk-agent-chat-list"
        tabindex="0"
        phx-keydown={close_all_chat_actions()}
        phx-key="Escape"
        class={[
          "dropdown-content z-[100] mt-3 w-80 max-w-[95vw] card bg-base-100 shadow-xl border border-base-200",
          "max-h-[calc(100dvh-var(--pk-agent-top,4rem)-1rem)]",
          "max-sm:fixed! max-sm:inset-x-2 max-sm:w-auto max-sm:max-w-none",
          "max-sm:top-[calc(var(--pk-agent-top,4rem)+0.25rem)] max-sm:mt-0"
        ]}
      >
        <div class="p-2">
          <button
            id="pk-agent-new-chat"
            type="button"
            phx-click={AdminDock.open() |> JS.push("new_chat") |> JS.focus(to: "#pk-agent-input")}
            class="btn btn-primary btn-sm w-full pointer-coarse:min-h-11 pointer-coarse:min-w-11"
          >
            <.icon name="hero-plus" class="w-4 h-4" /> {gettext("New chat")}
          </button>
        </div>
        <ul id="pk-agent-chats" class="menu menu-sm w-full min-h-0 max-h-96 overflow-y-auto flex-nowrap p-2 pt-0">
          <li :if={@chats == []} class="px-3 py-2 text-xs opacity-60">{gettext("No chats yet.")}</li>
          <%!-- flex-nowrap: the menu's wrapping <li> would size the row to its longest title --%>
          <li :for={chat <- @chats} id={"pk-agent-chat-#{chat.uuid}"} class="group flex-nowrap">
            <%= if @renaming == chat.uuid do %>
              <form
                id={"pk-agent-rename-form-#{chat.uuid}"}
                phx-submit="rename_chat"
                class="flex items-center gap-1 px-1"
              >
                <input type="hidden" name="uuid" value={chat.uuid} />
                <.input
                  id={"pk-agent-rename-title-#{chat.uuid}"}
                  name="title"
                  value={chat.title}
                  maxlength="200"
                  class="input-xs"
                  wrapper_class="flex-1 min-w-0"
                  aria-label={gettext("Title")}
                  autofocus
                />
                <button type="submit" class="btn btn-xs btn-primary pointer-coarse:min-h-11 pointer-coarse:min-w-11">
                  {gettext("Save")}
                </button>
                <button type="button" phx-click="cancel_rename" class="btn btn-xs btn-ghost pointer-coarse:min-h-11 pointer-coarse:min-w-11">
                  {gettext("Cancel")}
                </button>
              </form>
            <% else %>
              <div class={["flex items-center gap-1 pr-1", @current == chat.uuid && "menu-active"]}>
                <button
                  type="button"
                  data-role="open"
                  phx-click={
                    AdminDock.open()
                    |> JS.push("open_chat", value: %{uuid: chat.uuid})
                    |> JS.focus(to: "#pk-agent-panel")
                  }
                  class="flex-1 min-w-0 text-left pointer-coarse:min-h-11"
                >
                  <span class="block truncate">{chat_title(chat)}</span>
                  <span
                    :if={from_telegram?(chat)}
                    id={"pk-agent-chat-source-#{chat.uuid}"}
                    class="badge badge-info badge-xs"
                  >
                    {gettext("Telegram")}
                  </span>
                  <.chat_time id={"pk-agent-chat-time-#{chat.uuid}"} datetime={chat.last_message_at} />
                </button>
                <%!-- "Rename" and "Archive" behind one button, so a narrow list keeps them in reach --%>
                <button
                  type="button"
                  id={"pk-agent-chat-more-#{chat.uuid}"}
                  phx-click={toggle_chat_actions(chat.uuid)}
                  phx-keydown={close_chat_actions(chat.uuid)}
                  phx-key="Escape"
                  class="btn btn-ghost btn-xs btn-circle shrink-0 opacity-60 hover:opacity-100 pointer-coarse:min-h-11 pointer-coarse:min-w-11"
                  aria-expanded="false"
                  aria-controls={"pk-agent-chat-actions-#{chat.uuid}"}
                  aria-label={gettext("Actions: %{title}", title: chat_title(chat))}
                  title={gettext("Actions")}
                >
                  <.icon name="hero-ellipsis-horizontal" class="w-4 h-4" />
                </button>
              </div>
              <div id={"pk-agent-chat-actions-#{chat.uuid}"} class="hidden gap-1 px-2 pb-1">
                <button
                  type="button"
                  id={"pk-agent-rename-#{chat.uuid}"}
                  phx-click="start_rename"
                  phx-value-uuid={chat.uuid}
                  phx-keydown={close_chat_actions(chat.uuid)}
                  phx-key="Escape"
                  class="btn btn-ghost btn-xs flex-1 pointer-coarse:min-h-11 pointer-coarse:min-w-11"
                >
                  <.icon name="hero-pencil" class="w-3.5 h-3.5" /> {gettext("Rename")}
                </button>
                <button
                  type="button"
                  id={"pk-agent-archive-#{chat.uuid}"}
                  phx-click="archive_chat"
                  phx-value-uuid={chat.uuid}
                  phx-keydown={close_chat_actions(chat.uuid)}
                  phx-key="Escape"
                  class="btn btn-ghost btn-xs flex-1 pointer-coarse:min-h-11 pointer-coarse:min-w-11"
                >
                  <.icon name="hero-archive-box" class="w-3.5 h-3.5" /> {gettext("Archive")}
                </button>
              </div>
            <% end %>
          </li>
        </ul>
        <div :if={@next_cursor} class="p-2 pt-0">
          <button
            id="pk-agent-more-chats"
            type="button"
            phx-click="more_chats"
            class="btn btn-ghost btn-xs w-full pointer-coarse:min-h-11 pointer-coarse:min-w-11"
          >
            {gettext("More")}
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr(:upload, :any, required: true)
  attr(:user_uuid, :string, required: true)
  attr(:unsent, :list, required: true)
  attr(:turn_ref, :string, default: nil)
  attr(:activity, :any, required: true)
  attr(:speech?, :boolean, default: false)
  attr(:transcribing?, :boolean, default: false)

  defp composer(assigns) do
    ~H"""
    <form
      id="pk-agent-composer"
      phx-submit="send"
      phx-change="composer_change"
      class="border-t border-base-300 p-3 space-y-2 [@media(max-height:30rem)]:p-2 [@media(max-height:30rem)]:space-y-1"
    >
      <%!-- The files get what the text and the upload progress (a quarter of the window
           each at most) leave, one row at least --%>
      <ul
        :if={@unsent != []}
        id="pk-agent-attachments"
        class="flex flex-wrap gap-1.5 max-h-[max(3.5rem,50dvh-17rem)] overflow-y-auto"
      >
        <.attachment_chip :for={attachment <- @unsent} attachment={attachment} />
      </ul>
      <p :for={err <- upload_errors(@upload)} class="text-xs text-error">
        {Texts.upload_error(err)}
      </p>

      <input type="hidden" name="message[page]" value="" data-pk-agent-page />
      <input type="hidden" name="message[uploads_waiting]" value="" data-pk-agent-uploads-waiting />
      <%!-- A raw textarea: its hook owns its value (phx-update="ignore") --%>
      <textarea
        id="pk-agent-input"
        name="message[text]"
        phx-hook=".Composer"
        phx-update="ignore"
        phx-debounce="blur"
        rows="2"
        placeholder={gettext("Write a message…")}
        aria-label={gettext("Message")}
        class={[
          "textarea textarea-sm w-full resize-none text-sm [field-sizing:content] max-h-[min(12rem,25dvh)]",
          "[@media(max-height:30rem)]:min-h-11 [@media(max-height:30rem)]:max-h-16"
        ]}
      ></textarea>
      <%!-- The manager listens on the element it is placed in, where the file input is.
           Core's buttons in it (a file's pause, retry and cancel; the recorder's) are
           small: on a touch screen every button in it takes 44 px both ways --%>
      <div
        id="pk-agent-files"
        class="pointer-coarse:[&_button]:min-h-11 pointer-coarse:[&_button]:min-w-11"
      >
        <.upload_manager
          id="pk-agent-uploads"
          upload={@upload}
          layout={:inline}
          dropzone={false}
          max_concurrent={3}
          remember_scope={@user_uuid}
          class="max-h-[25dvh] [@media(max-height:30rem)]:max-h-14 overflow-y-auto"
        />
        <div class="flex items-center gap-2">
          <label
            for={@upload.ref}
            class="btn btn-ghost btn-sm btn-circle pointer-coarse:min-h-11 pointer-coarse:min-w-11"
            aria-label={gettext("Attach a file")}
            title={gettext("Attach a file")}
          >
            <.icon name="hero-paper-clip" class="w-4 h-4" />
          </label>
          <.live_file_input upload={@upload} class="hidden" />
          <%!-- The core's recorder.
               A direct live_component gets none of its function component's defaults, and a newer
               core's recorder reads start_button and upload when it renders: every attr is passed --%>
          <.live_component
            :if={@speech?}
            module={PhoenixKitWeb.Components.Core.AudioRecorder}
            id="pk-agent-mic"
            format={:wav_16k}
            max_seconds={PhoenixKitAgent.Speech.max_seconds()}
            label={gettext("Dictate")}
            busy={@transcribing?}
            errors={:inline}
            target={nil}
            portal={true}
            start_button={true}
            upload={nil}
            class={nil}
            send_label={nil}
            send_icon="hero-paper-airplane"
            sending_label={nil}
          />
          <span :if={@transcribing?} id="pk-agent-transcribing" role="status" class="flex items-center gap-1 text-xs text-base-content/60">
            <span class="loading loading-dots loading-xs"></span> {gettext("Writing down what you said…")}
          </span>
          <span class="flex-1"></span>
          <%!-- One place: "Stop" stands where "Send" is while a turn runs --%>
          <button
            :if={@turn_ref}
            id="pk-agent-stop"
            type="button"
            phx-click="stop"
            class="btn btn-sm btn-outline btn-error pointer-coarse:min-h-11 pointer-coarse:min-w-11"
            disabled={@activity == :stopping}
            aria-label={gettext("Stop")}
          >
            <.icon name="hero-stop" class="w-4 h-4" />
            <span class="max-[340px]:hidden">{gettext("Stop")}</span>
          </button>
          <button
            :if={!@turn_ref}
            id="pk-agent-send"
            type="submit"
            class="btn btn-sm btn-primary pointer-coarse:min-h-11 pointer-coarse:min-w-11"
            aria-label={gettext("Send")}
          >
            <.icon name="hero-paper-airplane" class="w-4 h-4" />
            <span class="max-[340px]:hidden">{gettext("Send")}</span>
          </button>
        </div>
      </div>
    </form>
    """
  end

  defp hooks(assigns) do
    ~H"""
    <script
      :type={Phoenix.LiveView.ColocatedHook}
      name=".DockState"
      runtime
      nonce={PhoenixKitWeb.CSP.nonce(:script)}
    >
      {
        mounted() {
          this.key = this.el.dataset.storageKey
          const state = this.read()
          // What the user chose, kept here: the class is on <body>, outside the
          // LiveView, and nothing else puts it back after a navigation.
          this.open = state.open === true
          this.width = typeof state.width === "number" ? this.clamp(state.width) : null
          this.apply()
          this.handleEvent("pk-agent:store", (patch) => this.write(patch))
          this.el.addEventListener("pointerdown", (event) => {
            const handle = event.target.closest("[data-pk-agent-resize]")
            if (handle) this.resize(event, handle)
          })
          this.el.addEventListener("click", (event) => {
            if (event.target.closest("[data-pk-agent-close]")) this.open = false
          })
          this.onStop = () => this.apply()
          window.addEventListener("phx:page-loading-stop", this.onStop)
          this.shown = document.body.classList.contains("pk-dock-open")
          this.watcher = new MutationObserver(() => this.watch())
          this.watcher.observe(document.body, {attributes: true, attributeFilter: ["class"]})
          this.restore()
        },
        updated() { this.apply() },
        reconnected() {
          this.apply()
          this.restore()
        },
        destroyed() {
          window.removeEventListener("phx:page-loading-stop", this.onStop)
          this.watcher.disconnect()
        },
        // The class on <body> is what shows the panel, whoever changes it, and
        // `open` follows it. A close told to the page holds: `apply()` does not
        // undo it.
        watch() {
          const shown = document.body.classList.contains("pk-dock-open")
          const closed = this.shown && !shown
          if (shown !== this.shown) this.open = shown
          this.shown = shown
          if (!closed) return
          window.dispatchEvent(new CustomEvent("pk-agent:close", {detail: {}}))
        },
        apply() {
          if (this.width) document.body.style.setProperty("--pk-dock-width", this.width + "px")
          // Only ever adds: closing is the user's own act (the close button).
          if (this.open === true) document.body.classList.add("pk-dock-open")
        },
        restore() {
          const state = this.read()
          this.pushEvent("restore", {
            // A close by a script is not in the memory: `apply()` ran, the class tells.
            open: state.open === true && document.body.classList.contains("pk-dock-open"),
            conversation_uuid: typeof state.conversation_uuid === "string" ? state.conversation_uuid : null
          })
        },
        read() {
          try {
            const value = JSON.parse(window.localStorage.getItem(this.key) || "{}")
            return value && typeof value === "object" ? value : {}
          } catch (_error) {
            return {}
          }
        },
        write(patch) {
          try {
            window.localStorage.setItem(this.key, JSON.stringify(Object.assign(this.read(), patch)))
          } catch (_error) {}
          // The server does not hear of a close by a script: its "open" (sent with
          // the chosen chat, when one is archived say) opens nothing by itself.
          if (typeof patch.open === "boolean") {
            this.open = patch.open && document.body.classList.contains("pk-dock-open")
          }
          if (typeof patch.width === "number") this.width = patch.width
        },
        clamp(width) {
          const most = Math.max(320, Math.min(900, window.innerWidth - 360))
          return Math.round(Math.min(most, Math.max(320, width)))
        },
        resize(event, handle) {
          event.preventDefault()
          handle.setPointerCapture(event.pointerId)
          let width = null
          const move = (e) => {
            width = this.clamp(window.innerWidth - e.clientX)
            document.body.style.setProperty("--pk-dock-width", width + "px")
          }
          // A drag ends with the pointer let go, or cancelled by the browser (a
          // touch taken for a gesture): either way its listeners go.
          const ends = ["pointerup", "pointercancel", "lostpointercapture"]
          const up = () => {
            handle.removeEventListener("pointermove", move)
            ends.forEach((type) => handle.removeEventListener(type, up))
            if (width) this.write({width: width})
            width = null
          }
          handle.addEventListener("pointermove", move)
          ends.forEach((type) => handle.addEventListener(type, up))
        }
      }
    </script>
    <script
      :type={Phoenix.LiveView.ColocatedHook}
      name=".Feed"
      runtime
      nonce={PhoenixKitWeb.CSP.nonce(:script)}
    >
      {
        mounted() {
          this.stick = true
          this.navigating = false
          this.conversation = this.el.dataset.conversation || ""
          this.restored = this.el.dataset.restored || ""
          this.restoredOnce = false
          this.fromBottom = 0
          this.away = null
          this.held = null
          // How long the chat may be gone and still count as a re-join.
          this.rejoinMs = 10000
          this.pin = () => { this.el.scrollTop = this.el.scrollHeight }
          // The feed is hidden (not removed) until it stands at its end, so
          // that no frame shows it at the top.
          this.hide()
          this.settle()
          this.el.addEventListener("scroll", () => {
            // A hidden panel (display: none) reports 0, and a sticky view that
            // is moved by a navigation is reset to 0: neither is the user.
            // Nor is the feed while its chat is gone (a re-join): it is empty.
            // Nor is the feed while a remembered place waits for its content.
            if (this.navigating || this.away || this.held !== null || this.el.clientHeight === 0) return
            this.fromBottom = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight
            this.stick = this.fromBottom < 48
          })
          this.observer = new MutationObserver(() => {
            if (this.held !== null) this.apply()
            else if (this.stick) this.pin()
          })
          this.observer.observe(this.el, {childList: true, subtree: true})
          // The content, not only the scroller: a picture or a rendered card
          // that grows late must keep the end in view while the user is there.
          this.resizer = new ResizeObserver(() => {
            if (this.stick) this.pin()
          })
          this.resizer.observe(this.el)
          if (this.el.firstElementChild) this.resizer.observe(this.el.firstElementChild)
          this.onStart = (event) => {
            // Only a live navigation moves this view, and it resets the scroll.
            if (event.detail && event.detail.kind === "redirect") {
              this.navigating = true
              this.navStick = this.stick
              // If the stop never comes, the user's scrolling counts again.
              clearTimeout(this.navFailsafe)
              this.navFailsafe = setTimeout(() => { this.navigating = false }, 3000)
            }
          }
          this.onStop = () => {
            clearTimeout(this.navFailsafe)
            if (this.navigating && this.navStick) this.stick = true
            this.navigating = false
            if (this.stick) this.settle()
            else this.show()
          }
          window.addEventListener("phx:page-loading-start", this.onStart)
          window.addEventListener("phx:page-loading-stop", this.onStop)
        },
        updated() {
          // Another chat, or the first restore after the mount: start at the end.
          // Later restores (a re-join) leave a user who reads older messages be.
          const conversation = this.el.dataset.conversation || ""
          const restored = this.el.dataset.restored || ""
          const first = !this.restoredOnce && restored !== this.restored
          if (restored !== this.restored) this.restoredOnce = true
          const previous = this.conversation
          this.conversation = conversation
          this.restored = restored
          if (conversation !== previous) this.release()
          if (conversation === "") {
            // A re-join mounts the panel afresh: no chat for a moment, then the
            // restore brings it back. Where the reader was is kept for that.
            if (previous !== "") {
              this.away = {
                conversation: previous,
                stick: this.stick,
                fromBottom: this.fromBottom,
                restored: restored,
                at: Date.now()
              }
            }
            return
          }
          const away = this.away
          this.away = null
          // Only a re-join: the restore changes `restored`, and follows at once.
          // The reader's own switch (a new chat, then this chat) does neither.
          if (away && away.conversation === conversation && restored !== away.restored &&
              Date.now() - away.at < this.rejoinMs) {
            // The same chat again: the end for a reader who was at the end,
            // else the place they were at (the distance from the end).
            this.stick = away.stick
            if (away.stick) {
              this.hide()
              this.settle()
            } else {
              this.hold(away.fromBottom)
            }
          } else if (conversation !== previous || first) {
            this.stick = true
            this.hide()
            this.settle()
          } else if (this.held !== null) {
            this.apply()
          } else if (this.stick) {
            this.pin()
          }
        },
        reconnected() {
          if (this.stick) this.pin()
        },
        destroyed() {
          window.removeEventListener("phx:page-loading-start", this.onStart)
          window.removeEventListener("phx:page-loading-stop", this.onStop)
          if (this.observer) this.observer.disconnect()
          if (this.resizer) this.resizer.disconnect()
          clearTimeout(this.failsafe)
          clearTimeout(this.navFailsafe)
          clearTimeout(this.heldFailsafe)
        },
        hide() {
          this.el.style.visibility = "hidden"
          clearTimeout(this.failsafe)
          this.failsafe = setTimeout(() => this.show(), 1500)
        },
        show() {
          clearTimeout(this.failsafe)
          this.el.style.visibility = ""
        },
        // The place to go back to waits until the content is tall enough for it
        // (the messages may come in a later patch than the chat): the browser
        // would clamp it to the top, and the scroll that follows would be taken
        // for the reader's.
        hold(fromBottom) {
          this.held = fromBottom
          // If the content never comes, the reader's own scrolling counts again.
          clearTimeout(this.heldFailsafe)
          this.heldFailsafe = setTimeout(() => { this.held = null }, 3000)
          this.apply()
        },
        apply() {
          if (this.held === null) return
          if (this.el.scrollHeight - this.el.clientHeight < this.held) return
          const fromBottom = this.held
          this.release()
          this.keep(fromBottom)
        },
        release() {
          this.held = null
          clearTimeout(this.heldFailsafe)
        },
        keep(fromBottom) {
          const put = () => {
            this.el.scrollTop = this.el.scrollHeight - this.el.clientHeight - fromBottom
            this.fromBottom = fromBottom
          }
          put()
          requestAnimationFrame(() => {
            put()
            requestAnimationFrame(put)
          })
        },
        settle() {
          this.pin()
          requestAnimationFrame(() => {
            this.pin()
            requestAnimationFrame(() => {
              this.pin()
              this.show()
            })
          })
        }
      }
    </script>
    <script
      :type={Phoenix.LiveView.ColocatedHook}
      name=".Composer"
      runtime
      nonce={PhoenixKitWeb.CSP.nonce(:script)}
    >
      {
        mounted() {
          this.el.addEventListener("keydown", (event) => {
            if (event.key !== "Enter" || event.isComposing) return
            // A touch screen's Enter breaks the line (its keyboard has no Shift+Enter
            // to speak of); the button sends. Ctrl/Cmd+Enter send on any screen.
            if (event.ctrlKey || event.metaKey || (!event.shiftKey && !this.touch())) {
              event.preventDefault()
              if (this.el.form) this.el.form.requestSubmit()
            }
          })
          if (this.el.form) {
            this.el.form.addEventListener("submit", () => {
              // "Send" gives its place to "Stop": the focus on it goes to the text,
              // not to <body> (a touch screen keeps it off the text: the keyboard).
              const send = this.el.form.querySelector("#pk-agent-send")
              if (send && document.activeElement === send && !this.touch()) this.el.focus()
              const page = this.el.form.querySelector("[data-pk-agent-page]")
              if (page) page.value = window.location.pathname
              // Files the upload manager still holds in the browser are no entry
              // of the server's yet: it is told, and refuses the send.
              const waiting = this.el.form.querySelector("[data-pk-agent-uploads-waiting]")
              if (waiting) {
                const busy = this.el.form.querySelector(
                  '#pk-agent-uploads li[data-state="queued"], #pk-agent-uploads li[data-state="uploading"]'
                )
                waiting.value = busy ? "1" : ""
              }
            }, true)
          }
          this.handleEvent("pk-agent:sent", () => {
            this.el.value = ""
            this.fit()
          })
          // Dictated words join what is typed; the person edits and sends.
          this.handleEvent("pk-agent:dictated", ({ text }) => {
            const typed = this.el.value
            const gap = typed === "" || /\s$/.test(typed) ? "" : " "
            this.el.value = typed + gap + text
            this.fit()
            this.el.focus()
            this.el.setSelectionRange(this.el.value.length, this.el.value.length)
          })
          this.sizesItself = typeof CSS !== "undefined" && !!CSS.supports &&
            CSS.supports("field-sizing", "content")
          if (this.sizesItself) return
          this.el.addEventListener("input", () => this.fit())
          // Measured again when its width changes: another width wraps the text
          // anew, and a panel that was hidden (width 0) could not be measured.
          this.width = null
          this.resizer = new ResizeObserver(() => {
            if (this.el.clientWidth === this.width) return
            this.width = this.el.clientWidth
            this.fit()
          })
          this.resizer.observe(this.el)
        },
        destroyed() {
          if (this.resizer) this.resizer.disconnect()
        },
        // The field as high as its text, for a browser without `field-sizing`;
        // its CSS holds the least and the most.
        fit() {
          if (this.sizesItself) return
          // The form keeps its height while the field is measured at its own two
          // rows: a feed that grew for that moment would lose its place.
          const form = this.el.form
          if (form) form.style.minHeight = form.offsetHeight + "px"
          this.el.style.height = ""
          const border = this.el.offsetHeight - this.el.clientHeight
          if (this.el.scrollHeight > this.el.clientHeight) {
            this.el.style.height = this.el.scrollHeight + border + "px"
          }
          if (form) form.style.minHeight = ""
        },
        // A touch screen without a mouse, asked each time (a keyboard may come).
        touch() {
          return typeof window.matchMedia === "function" &&
            window.matchMedia("(pointer: coarse) and (hover: none)").matches
        }
      }
    </script>
    <script
      :type={Phoenix.LiveView.ColocatedHook}
      name=".Turn"
      runtime
      nonce={PhoenixKitWeb.CSP.nonce(:script)}
    >
      {
        mounted() {
          this.turn = ""
          this.away = null
          this.check()
        },
        // A re-join renders the panel afresh, with no chat, before `restore`
        // brings the chat back: the turn shown is not told done, then started
        // again. What the panel shows is judged once the answer to `restore`
        // (a new `data-restored`) is in, or after a few seconds without it.
        disconnected() { this.away = {restored: null} },
        reconnected() {
          if (!this.away) return
          this.away.restored = this.el.dataset.restored
          clearTimeout(this.awayTimer)
          this.awayTimer = setTimeout(() => this.back(), 5000)
        },
        updated() {
          if (this.away && (this.away.restored === null || this.el.dataset.restored === this.away.restored)) return
          this.back()
        },
        destroyed() {
          clearTimeout(this.awayTimer)
          if (this.turn) this.tell("done")
        },
        back() {
          clearTimeout(this.awayTimer)
          this.away = null
          this.check()
        },
        // The turn shown, by its ref: another chat's running turn is another turn.
        check() {
          const turn = this.el.dataset.running === "true" ? (this.el.dataset.turn || "?") : ""
          if (turn === this.turn) return
          if (this.turn) this.tell("done")
          this.turn = turn
          if (turn) this.tell("start")
        },
        tell(state) {
          window.dispatchEvent(new CustomEvent("pk-agent:turn", {detail: {state: state}}))
        }
      }
    </script>
    <script
      :type={Phoenix.LiveView.ColocatedHook}
      name=".Waiting"
      runtime
      nonce={PhoenixKitWeb.CSP.nonce(:script)}
    >
      {
        mounted() { this.arm() },
        updated() { this.arm() },
        reconnected() { this.arm() },
        destroyed() { clearTimeout(this.timer) },
        arm() {
          clearTimeout(this.timer)
          this.el.removeAttribute("data-timed-out")
          const ms = parseInt(this.el.dataset.timeoutMs, 10)
          if (ms > 0) this.timer = setTimeout(() => this.el.setAttribute("data-timed-out", "true"), ms)
        }
      }
    </script>
    """
  end

  # The row's "⋯" opens and closes the row's actions; Escape on "⋯" or on an
  # action (LiveView matches a key binding on the event's target only) closes
  # them and gives the focus back to "⋯". JS commands, so a patch of the list
  # keeps them.
  defp toggle_chat_actions(uuid) do
    JS.toggle(to: "#pk-agent-chat-actions-#{uuid}", display: "flex")
    |> JS.toggle_attribute({"aria-expanded", "true", "false"},
      to: "#pk-agent-chat-more-#{uuid}"
    )
  end

  defp close_chat_actions(uuid) do
    JS.hide(to: "#pk-agent-chat-actions-#{uuid}")
    |> JS.set_attribute({"aria-expanded", "false"}, to: "#pk-agent-chat-more-#{uuid}")
    |> JS.focus(to: "#pk-agent-chat-more-#{uuid}")
  end

  # Escape on the list itself (where a click on "⋯" leaves the focus in
  # Safari): every row's actions close.
  defp close_all_chat_actions do
    JS.hide(to: "#pk-agent-chat-list [id^='pk-agent-chat-actions-']")
    |> JS.set_attribute({"aria-expanded", "false"},
      to: "#pk-agent-chat-list [id^='pk-agent-chat-more-']"
    )
  end

  defp chat_title(%{title: title}) when is_binary(title) and title != "", do: title
  defp chat_title(_conversation), do: gettext("New chat")

  defp from_telegram?(%{metadata: %{"source" => "telegram"}}), do: true
  defp from_telegram?(_conversation), do: false

  defp activity_text(:stopping), do: gettext("Stopping…")

  defp activity_text({:tool, [_ | _] = names}),
    do: gettext("Calling a tool: %{names}…", names: Enum.join(names, ", "))

  defp activity_text({:tool, _none}), do: gettext("Calling a tool…")
  defp activity_text(_thinking), do: gettext("Thinking…")

  defp activity_key({:tool, _names}), do: "tool"
  defp activity_key(activity), do: to_string(activity)
end
