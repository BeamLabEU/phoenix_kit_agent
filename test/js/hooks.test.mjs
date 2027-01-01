// Behaviour of the chat panel's browser hooks (`.DockState`, `.Feed`,
// `.Composer`, `.Turn`) on a small fake DOM. Run by `Web.DockTest` ("the
// browser hooks:") with the hooks' own source, taken from the rendered panel,
// in HOOK_DOCK / HOOK_FEED / HOOK_COMPOSER / HOOK_TURN.
import test from "node:test"
import assert from "node:assert/strict"
import fs from "node:fs"

const source = (name) => fs.readFileSync(process.env[name], "utf8")
// The colocated hook's script registers a function that returns the hook.
const load = (name) => {
  const registry = {}
  const before = globalThis.window
  globalThis.window = registry
  new Function(source(name))()
  globalThis.window = before
  return Object.values(registry)[0]()
}

// ── a fake browser: manual frames and timers, listeners that can be fired ──

function listeners() {
  const map = {}
  return {
    add: (type, fn) => (map[type] ||= []).push(fn),
    remove: (type, fn) => (map[type] = (map[type] || []).filter((f) => f !== fn)),
    fire: (type, event = {}) => (map[type] || []).slice().forEach((fn) => fn(event))
  }
}

function environment() {
  const win = listeners()
  let frames = []
  let timers = new Map()
  let nextTimer = 1

  globalThis.window = {
    addEventListener: win.add,
    removeEventListener: win.remove,
    location: {pathname: "/admin/orders"}
  }
  globalThis.document = {activeElement: null}
  globalThis.requestAnimationFrame = (fn) => frames.push(fn)
  globalThis.setTimeout = (fn, ms) => {
    timers.set(nextTimer, {fn, ms})
    return nextTimer++
  }
  globalThis.clearTimeout = (id) => timers.delete(id)
  globalThis.MutationObserver = class {
    constructor(fn) { this.fn = fn; env.mutation = this }
    observe() {}
    disconnect() {}
  }
  globalThis.ResizeObserver = class {
    constructor(fn) { this.fn = fn }
    observe() {}
    disconnect() {}
  }

  const env = {
    window: win,
    // Frames the hooks asked for, run until none is left.
    frames() {
      for (let i = 0; i < 10 && frames.length > 0; i++) {
        const now = frames
        frames = []
        now.forEach((fn) => fn())
      }
    },
    timers: () => timers.size,
    // Every timer that is waiting, as if its time had come.
    fireTimers() {
      const due = [...timers.values()]
      timers = new Map()
      due.forEach(({fn}) => fn())
    }
  }
  return env
}

// A scroller: `content` is its scrollHeight, `scrollTop` is clamped as the
// browser does, and a change of either queues a scroll event for `deliver()`.
function scroller(dataset, client = 400) {
  const scroll = listeners()
  let top = 0
  let content = 0
  let pending = false
  const el = {
    dataset,
    style: {},
    clientHeight: client,
    firstElementChild: {},
    addEventListener: scroll.add,
    get scrollHeight() { return content },
    get scrollTop() { return top },
    set scrollTop(value) {
      const next = Math.max(0, Math.min(value, Math.max(0, content - client)))
      if (next !== top) pending = true
      top = next
    },
    // The browser delivers a scroll event after the position changed.
    deliver() {
      if (pending) { pending = false; scroll.fire("scroll") }
    },
    grow(height) {
      content = height
      const next = Math.min(top, Math.max(0, content - client))
      if (next !== top) pending = true
      top = next
    }
  }
  return el
}

function feed(env, conversation = "chat-a") {
  const def = load("HOOK_FEED")
  const el = scroller({conversation, restored: "0"})
  const hook = Object.assign(Object.create(def), {el})
  const rig = {
    el,
    hook,
    // The server patches the element: its data attributes, its content.
    patch({conversation, restored, height}) {
      if (conversation === undefined) delete el.dataset.conversation
      else el.dataset.conversation = conversation
      el.dataset.restored = restored
      el.grow(height)
      hook.updated()
    },
    settle() { env.frames(); el.deliver(); env.frames(); el.deliver() },
    read(distance) { el.scrollTop = el.scrollHeight - el.clientHeight - distance; el.deliver() },
    fromBottom: () => el.scrollHeight - el.scrollTop - el.clientHeight
  }
  el.grow(1000)
  hook.mounted()
  rig.settle()
  return rig
}

// ── .DockState ──────────────────────────────────────────────────────

const OPEN = "pk-dock-open"

// `stored`: what the browser remembers of the panel; `onBody`: the classes
// <body> has when the hook mounts. Changes of the class reach the hook's
// observer when `seen()` is called, as the browser does after a task.
function dockState({stored = {}, onBody = []} = {}) {
  const env = environment()
  const classes = new Set(onBody)
  const events = []
  const pushed = []
  const handlers = {}
  const on = listeners()
  let watching = null
  globalThis.MutationObserver = class {
    constructor(fn) { this.fn = fn }
    observe(el, options) { watching = {el, options, fn: this.fn} }
    disconnect() { watching = null }
  }
  globalThis.document.body = {
    classList: {
      add: (name) => classes.add(name),
      remove: (name) => classes.delete(name),
      contains: (name) => classes.has(name)
    },
    style: {setProperty() {}}
  }
  let memory = JSON.stringify(stored)
  globalThis.window.localStorage = {getItem: () => memory, setItem: (_key, value) => { memory = value }}
  globalThis.window.dispatchEvent = (event) => events.push(event)
  const def = load("HOOK_DOCK")
  const el = {dataset: {storageKey: "pk-agent-dock:u"}, addEventListener: on.add}
  const hook = Object.assign(Object.create(def), {
    el,
    handleEvent: (name, fn) => { handlers[name] = fn },
    pushEvent: (name, payload) => pushed.push([name, payload])
  })
  hook.mounted()
  const seen = () => { if (watching) watching.fn([]) }
  return {
    env,
    classes,
    pushed,
    seen,
    watching: () => watching,
    open() { classes.add(OPEN); seen() },
    // The close button: the hook hears the click, then its JS command runs.
    button() {
      on.fire("click", {target: {closest: (selector) => selector === "[data-pk-agent-close]" ? {} : null}})
      classes.delete(OPEN)
      seen()
    },
    // Whatever else takes the class away: a host's script, `AdminDock.close/0`.
    elsewhere() { classes.delete(OPEN); seen() },
    patch() { hook.updated(); seen() },
    // The server keeps the panel and the chosen chat in the browser.
    store(patch) { handlers["pk-agent:store"](patch) },
    // What the last join told the server of the panel.
    restored: () => pushed.filter(([name]) => name === "restore").at(-1)[1].open,
    rejoin() { hook.reconnected(); seen() },
    destroy() { hook.destroyed() },
    told: () => events.map((event) => {
      assert.ok(event instanceof CustomEvent)
      assert.deepEqual(event.detail, {})
      return event.type
    })
  }
}

test("the host is told once when the panel is closed by its button", () => {
  const rig = dockState({stored: {open: true}})
  assert.ok(rig.classes.has(OPEN))
  rig.seen()
  assert.deepEqual(rig.told(), [])
  rig.button()
  assert.deepEqual(rig.told(), ["pk-agent:close"])
  // Later patches and other classes of <body> say nothing new.
  rig.patch()
  rig.classes.add("pk-agent-compact")
  rig.seen()
  assert.deepEqual(rig.told(), ["pk-agent:close"])
})

test("each close is told, also one the panel's button did not make", () => {
  const rig = dockState({stored: {open: true}})
  rig.elsewhere()
  assert.deepEqual(rig.told(), ["pk-agent:close"])
  // What was told holds: a patch of the panel does not open it again.
  rig.patch()
  assert.ok(!rig.classes.has(OPEN))
  rig.open()
  assert.deepEqual(rig.told(), ["pk-agent:close"])
  rig.button()
  assert.deepEqual(rig.told(), ["pk-agent:close", "pk-agent:close"])
})

test("a close by a script holds over a re-join, and the first join still opens what was open", () => {
  const rig = dockState({stored: {open: true}})
  assert.equal(rig.restored(), true)
  rig.rejoin()
  assert.equal(rig.restored(), true)
  rig.elsewhere()
  rig.rejoin()
  assert.equal(rig.restored(), false)
  assert.ok(!rig.classes.has(OPEN))
  assert.deepEqual(rig.told(), ["pk-agent:close"])
})

test("the server's word that the panel is open does not undo a close by a script", () => {
  const rig = dockState({stored: {open: true}})
  rig.elsewhere()
  // The open chat is archived from the list in the header, say.
  rig.store({open: true, conversation_uuid: null})
  rig.patch()
  assert.ok(!rig.classes.has(OPEN))
  assert.deepEqual(rig.told(), ["pk-agent:close"])
})

test("a panel opened by the user is kept open, whichever comes first: the class or the server", () => {
  for (const serverFirst of [true, false]) {
    const rig = dockState()
    if (serverFirst) rig.store({open: true})
    rig.open()
    if (!serverFirst) rig.store({open: true})
    // Gone and put back before the observer looked: no close.
    rig.classes.delete(OPEN)
    rig.patch()
    assert.ok(rig.classes.has(OPEN))
    assert.deepEqual(rig.told(), [])
  }
})

test("a panel that is closed when the page loads tells nothing", () => {
  const rig = dockState()
  rig.seen()
  rig.patch()
  assert.deepEqual(rig.told(), [])
})

test("a panel found open on <body> by a new hook is told when it closes", () => {
  const rig = dockState({onBody: [OPEN]})
  rig.elsewhere()
  assert.deepEqual(rig.told(), ["pk-agent:close"])
})

test("only the class of <body> is watched, and no longer once the widget is gone", () => {
  const rig = dockState({stored: {open: true}})
  assert.equal(rig.watching().el, globalThis.document.body)
  assert.deepEqual(rig.watching().options, {attributes: true, attributeFilter: ["class"]})
  rig.destroy()
  assert.equal(rig.watching(), null)
  assert.deepEqual(rig.told(), [])
})

// ── .Feed ───────────────────────────────────────────────────────────

test("the feed starts at the end and is shown", () => {
  const rig = feed(environment())
  assert.equal(rig.fromBottom(), 0)
  assert.equal(rig.el.style.visibility, "")
})

// A re-join mounts the panel afresh, so the join renders no chat and an
// empty feed (restored back at 0); the restore that follows brings the chat
// and its messages back. `restoredBefore`: whether the browser had restored
// the panel once already since the hook mounted.
for (const restoredBefore of [true, false]) {
  const how = restoredBefore ? "after a restore" : "with no restore before"

  test(`a re-join leaves a reader who scrolled up where they were (${how})`, () => {
    const rig = feed(environment())
    if (restoredBefore) rig.patch({conversation: "chat-a", restored: "1", height: 1000})
    rig.read(500)
    assert.equal(rig.fromBottom(), 500)

    rig.patch({conversation: undefined, restored: "0", height: 0})
    rig.el.deliver()
    rig.patch({conversation: "chat-a", restored: "1", height: 1000})
    rig.settle()

    assert.equal(rig.fromBottom(), 500)
    assert.equal(rig.el.style.visibility, "")

    // Still a reader of older messages: a new message does not pull them down.
    rig.el.grow(1100)
    rig.hook.observer.fn()
    assert.equal(rig.fromBottom(), 600)
  })

  test(`a re-join leaves a reader who was at the end at the end (${how})`, () => {
    const rig = feed(environment())
    if (restoredBefore) rig.patch({conversation: "chat-a", restored: "1", height: 1000})
    rig.patch({conversation: undefined, restored: "0", height: 0})
    rig.el.deliver()
    rig.patch({conversation: "chat-a", restored: "1", height: 1000})
    rig.settle()

    assert.equal(rig.fromBottom(), 0)
    assert.equal(rig.el.style.visibility, "")

    rig.el.grow(1100)
    rig.hook.observer.fn()
    assert.equal(rig.fromBottom(), 0)
  })
}

test("another chat starts at its end, whatever the reader did in the last", () => {
  const rig = feed(environment())
  rig.read(500)

  rig.patch({conversation: "chat-b", restored: "0", height: 2000})
  rig.settle()

  assert.equal(rig.fromBottom(), 0)
  assert.equal(rig.el.style.visibility, "")
})

test("a restored chat whose messages come in a later patch keeps the reader's place", () => {
  const rig = feed(environment())
  rig.read(500)

  rig.patch({conversation: undefined, restored: "0", height: 0})
  rig.el.deliver()
  // The chat is back, its messages are not yet.
  rig.patch({conversation: "chat-a", restored: "1", height: 100})
  rig.settle()
  rig.patch({conversation: "chat-a", restored: "1", height: 1000})
  rig.settle()

  assert.equal(rig.fromBottom(), 500)
  rig.el.grow(1100)
  rig.hook.observer.fn()
  assert.equal(rig.fromBottom(), 600)
})

test("a restored chat whose messages come as a change of the content keeps the reader's place", () => {
  const rig = feed(environment())
  rig.read(500)

  rig.patch({conversation: undefined, restored: "0", height: 0})
  rig.el.deliver()
  rig.patch({conversation: "chat-a", restored: "1", height: 100})
  rig.settle()
  rig.el.grow(1000)
  rig.hook.observer.fn()
  rig.settle()

  assert.equal(rig.fromBottom(), 500)
})

test("a reader who scrolls before the held place can be applied is not moved back", () => {
  const env = environment()
  const rig = feed(env)
  rig.read(500)

  rig.patch({conversation: undefined, restored: "0", height: 0})
  rig.el.deliver()
  rig.patch({conversation: "chat-a", restored: "1", height: 100})
  rig.settle()
  // The place was never applied (no content for it): after the wait, the
  // reader's own scrolling counts again.
  env.fireTimers()
  rig.el.grow(1000)
  rig.read(200)
  rig.el.grow(1100)
  rig.hook.observer.fn()
  assert.equal(rig.fromBottom(), 300)
})

test("the same chat opened again after a new chat starts at its end", () => {
  const rig = feed(environment())
  rig.read(500)

  // "New chat" empties the feed; the panel was not restored.
  rig.patch({conversation: undefined, restored: "0", height: 0})
  rig.el.deliver()
  rig.patch({conversation: "chat-a", restored: "0", height: 1000})
  rig.settle()

  assert.equal(rig.fromBottom(), 0)
})

test("a chat that comes back long after the feed was emptied starts at its end", () => {
  const rig = feed(environment())
  rig.read(500)

  rig.patch({conversation: undefined, restored: "0", height: 0})
  rig.el.deliver()
  const now = Date.now
  Date.now = () => now() + 60000
  try {
    rig.patch({conversation: "chat-a", restored: "1", height: 1000})
  } finally {
    Date.now = now
  }
  rig.settle()

  assert.equal(rig.fromBottom(), 0)
})

test("a different chat after a re-join starts at its end", () => {
  const rig = feed(environment())
  rig.read(500)

  rig.patch({conversation: undefined, restored: "0", height: 0})
  rig.el.deliver()
  rig.patch({conversation: "chat-b", restored: "1", height: 2000})
  rig.settle()

  assert.equal(rig.fromBottom(), 0)
})

test("a live navigation keeps a reader at the end there, and a reader above where they are", () => {
  const env = environment()
  const rig = feed(env)

  // At the end: the navigation resets the scroll, the feed goes back to the end.
  env.window.fire("phx:page-loading-start", {detail: {kind: "redirect"}})
  rig.el.scrollTop = 0
  rig.el.deliver()
  env.window.fire("phx:page-loading-stop")
  rig.settle()
  assert.equal(rig.fromBottom(), 0)

  // Above the end: the same reset is not the reader's doing, and what they
  // read is not pinned down either.
  rig.read(500)
  env.window.fire("phx:page-loading-start", {detail: {kind: "redirect"}})
  rig.el.deliver()
  env.window.fire("phx:page-loading-stop")
  rig.settle()
  assert.equal(rig.fromBottom(), 500)
})

test("a hidden panel does not count as a reader who left the end", () => {
  const rig = feed(environment())
  rig.el.clientHeight = 0
  rig.el.scrollTop = 0
  rig.el.deliver()
  rig.el.clientHeight = 400
  rig.el.grow(1100)
  rig.hook.observer.fn()
  assert.equal(rig.fromBottom(), 0)
})

// ── .Composer ───────────────────────────────────────────────────────

function composer({states}) {
  const env = environment()
  const def = load("HOOK_COMPOSER")
  const form = listeners()
  const page = {value: ""}
  const waiting = {value: "stale"}
  const items = states.map((state) => ({dataset: {state}}))
  const el = {
    addEventListener: () => {},
    value: "text",
    form: {
      addEventListener: form.add,
      querySelector(selector) {
        if (selector === "[data-pk-agent-page]") return page
        if (selector === "[data-pk-agent-uploads-waiting]") return waiting
        // The manager's rows that are queued or moving.
        const wanted = ["queued", "uploading"].filter((s) => selector.includes(`data-state="${s}"`))
        return items.find((item) => wanted.includes(item.dataset.state)) || null
      }
    }
  }
  const hook = Object.assign(Object.create(def), {el, handleEvent() {}})
  hook.mounted()
  form.fire("submit")
  return {env, page, waiting}
}

test("a send tells the server the page and whether a file is still on its way", () => {
  for (const states of [["queued"], ["uploading"], ["done", "queued"]]) {
    const {page, waiting} = composer({states})
    assert.equal(page.value, "/admin/orders")
    assert.equal(waiting.value, "1", states.join())
  }
})

test("paused, failed, skipped and finished files do not hold a send", () => {
  const {waiting} = composer({states: ["paused", "failed", "skipped", "done"]})
  assert.equal(waiting.value, "")
})

// Enter in the composer: `touch` says what `matchMedia` answers for a touch
// screen without a mouse; `null` is a browser without `matchMedia`.
const TOUCH_QUERY = "(pointer: coarse) and (hover: none)"

function typing(touch) {
  environment()
  if (touch !== null) {
    globalThis.window.matchMedia = (query) => ({media: query, matches: query === TOUCH_QUERY && touch})
  }
  const def = load("HOOK_COMPOSER")
  const keys = listeners()
  let sent = 0
  const el = {
    addEventListener: keys.add,
    value: "",
    form: {addEventListener() {}, querySelector: () => null, requestSubmit() { sent++ }}
  }
  const hook = Object.assign(Object.create(def), {el, handleEvent() {}})
  hook.mounted()
  // What one key press did: sent the form, or left the browser to break the line.
  return (modifiers = {}) => {
    const before = sent
    let prevented = false
    keys.fire("keydown", {
      key: "Enter", shiftKey: false, ctrlKey: false, metaKey: false, altKey: false,
      isComposing: false, ...modifiers, preventDefault() { prevented = true }
    })
    if (sent > before) {
      assert.ok(prevented, "a send keeps the line break out of the text")
      return "send"
    }
    assert.ok(!prevented, "no send leaves the key to the browser")
    return "newline"
  }
}

test("with a mouse or no matchMedia: Enter sends, Shift+Enter breaks the line", () => {
  for (const touch of [false, null]) {
    const press = typing(touch)
    assert.equal(press(), "send")
    assert.equal(press({shiftKey: true}), "newline")
    assert.equal(press({ctrlKey: true}), "send")
    assert.equal(press({metaKey: true}), "send")
  }
})

test("on a touch screen Enter breaks the line, Ctrl+Enter and Cmd+Enter send", () => {
  const press = typing(true)
  assert.equal(press(), "newline")
  assert.equal(press({shiftKey: true}), "newline")
  assert.equal(press({ctrlKey: true}), "send")
  assert.equal(press({metaKey: true}), "send")
})

test("Enter while an input method composes is left to the input method", () => {
  for (const touch of [false, true]) {
    const press = typing(touch)
    assert.equal(press({isComposing: true}), "newline")
    assert.equal(press({isComposing: true, ctrlKey: true}), "newline")
  }
})

test("another key does nothing", () => {
  const press = typing(false)
  assert.equal(press({key: "a"}), "newline")
})

test("the screen is asked at each key, so a keyboard attached later counts", () => {
  environment()
  let touch = true
  globalThis.window.matchMedia = (query) => ({media: query, matches: query === TOUCH_QUERY && touch})
  const def = load("HOOK_COMPOSER")
  const keys = listeners()
  let sent = 0
  const el = {
    addEventListener: keys.add,
    form: {addEventListener() {}, querySelector: () => null, requestSubmit() { sent++ }}
  }
  Object.assign(Object.create(def), {el, handleEvent() {}}).mounted()
  const enter = {key: "Enter", shiftKey: false, ctrlKey: false, metaKey: false, isComposing: false, preventDefault() {}}
  keys.fire("keydown", enter)
  assert.equal(sent, 0)
  touch = false
  keys.fire("keydown", enter)
  assert.equal(sent, 1)
})

// The field with its layout: two rows are 56 px (a line is 20), its CSS lets it
// grow to 190; `lines` is what its text takes, `width` 0 is a hidden panel.
function field({fieldSizing = false, width = 300} = {}) {
  environment()
  if (fieldSizing) globalThis.CSS = {supports: (name, value) => name === "field-sizing" && value === "content"}
  else delete globalThis.CSS
  let resized = null
  globalThis.ResizeObserver = class {
    constructor(fn) { resized = fn }
    observe() {}
    disconnect() { resized = null }
  }
  const def = load("HOOK_COMPOSER")
  const on = listeners()
  const pushed = {}
  const form = {
    style: {},
    offsetHeight: 116,
    addEventListener() {},
    querySelector: () => null
  }
  let lines = 1
  const el = {
    style: {height: ""},
    value: "",
    form,
    clientWidth: width,
    addEventListener: on.add,
    focus() {},
    setSelectionRange() {},
    get clientHeight() {
      if (this.clientWidth === 0) return 0
      const set = this.style.height === "" ? 56 : parseFloat(this.style.height) - 2
      return Math.min(190, Math.max(56, set))
    },
    get offsetHeight() { return this.clientWidth === 0 ? 0 : this.clientHeight + 2 },
    get scrollHeight() {
      if (this.clientWidth === 0) return 0
      assert.equal(form.style.minHeight, "116px", "the form keeps its height while the field is measured")
      return Math.max(this.clientHeight, lines * 20 + 16)
    }
  }
  const hook = Object.assign(Object.create(def), {el, handleEvent: (name, fn) => { pushed[name] = fn }})
  hook.mounted()
  return {
    el,
    // The text now takes `count` lines, however it came there.
    takes(count) { lines = count },
    type(count) { lines = count; on.fire("input") },
    push: (name, payload) => pushed[name](payload),
    resize(to) { el.clientWidth = to; if (resized) resized() },
    destroy() { hook.destroyed(); return resized },
    height() { assert.equal(form.style.minHeight || "", ""); return el.style.height }
  }
}

test("without field-sizing the text's field grows as it is written and shrinks back", () => {
  const rig = field()
  rig.type(2)
  assert.equal(rig.height(), "", "two lines fit in the two rows")
  rig.type(5)
  assert.equal(rig.height(), "118px")
  rig.type(3)
  assert.equal(rig.height(), "78px")
  rig.type(1)
  assert.equal(rig.height(), "")
})

test("the field grows for dictated words and is two rows again once the message is sent", () => {
  const rig = field()
  rig.takes(6)
  rig.push("pk-agent:dictated", {text: "a long dictated message"})
  assert.equal(rig.el.value, "a long dictated message")
  assert.equal(rig.height(), "138px")
  rig.takes(1)
  rig.push("pk-agent:sent")
  assert.equal(rig.el.value, "")
  assert.equal(rig.height(), "")
})

test("a text that was there before, or in a hidden panel, is measured once the field has a width", () => {
  const rig = field({width: 0})
  rig.type(4)
  assert.equal(rig.height(), "")
  rig.resize(300)
  assert.equal(rig.height(), "98px")
  // A narrower panel wraps the text anew.
  rig.takes(7)
  rig.resize(200)
  assert.equal(rig.height(), "158px")
  // A change of the height alone (its own) is not measured again.
  rig.takes(2)
  rig.resize(200)
  assert.equal(rig.height(), "158px")
  assert.equal(rig.destroy(), null)
})

test("a browser with field-sizing is left to it", () => {
  const rig = field({fieldSizing: true})
  rig.type(6)
  assert.equal(rig.height(), "")
  rig.push("pk-agent:dictated", {text: "words"})
  rig.push("pk-agent:sent")
  assert.equal(rig.height(), "")
  assert.equal(rig.destroy(), null)
  delete globalThis.CSS
})

// ── .Turn ───────────────────────────────────────────────────────────

// `turn`: the ref of the turn shown, or null for none.
function turn(ref) {
  const env = environment()
  const events = []
  globalThis.window.dispatchEvent = (event) => events.push(event)
  const def = load("HOOK_TURN")
  const el = {dataset: {}}
  const show = (next, restored) => {
    el.dataset.running = String(next !== null)
    if (next === null) delete el.dataset.turn
    else el.dataset.turn = next
    if (restored !== undefined) el.dataset.restored = String(restored)
  }
  show(ref)
  const hook = Object.assign(Object.create(def), {el})
  hook.mounted()
  const states = () => events.map((event) => {
    assert.equal(event.type, "pk-agent:turn")
    assert.ok(event instanceof CustomEvent)
    return event.detail.state
  })
  return {
    env,
    states,
    patch(next, restored) { show(next, restored); hook.updated() },
    destroy() { hook.destroyed() },
    disconnect() { hook.disconnected() },
    // The join's patch (a panel with no chat, `restored` back to 0), then
    // `reconnected()`, as LiveView does on a re-join.
    rejoin() { show(null, 0); hook.updated(); hook.reconnected() }
  }
}

test("the host is told when a turn starts and when it is done", () => {
  const rig = turn(null)
  assert.deepEqual(rig.states(), [])
  rig.patch("turn-a")
  assert.deepEqual(rig.states(), ["start"])
  // Other patches of the panel while the turn runs say nothing new.
  rig.patch("turn-a")
  assert.deepEqual(rig.states(), ["start"])
  rig.patch(null)
  assert.deepEqual(rig.states(), ["start", "done"])
  rig.patch(null)
  rig.destroy()
  assert.deepEqual(rig.states(), ["start", "done"])
})

test("another chat's running turn is another turn: done, then start", () => {
  const rig = turn("turn-a")
  rig.patch("turn-b")
  assert.deepEqual(rig.states(), ["start", "done", "start"])
})

test("a panel that mounts on a running turn says start, and done when it goes away", () => {
  const rig = turn("turn-a")
  assert.deepEqual(rig.states(), ["start"])
  rig.destroy()
  assert.deepEqual(rig.states(), ["start", "done"])
})

test("a re-join while a turn runs says nothing when restore brings the same turn back", () => {
  const rig = turn(null)
  const env = rig.env
  rig.patch("turn-a", 3)
  rig.disconnect()
  rig.rejoin()
  assert.deepEqual(rig.states(), ["start"])
  // The answer to `restore`: the same chat, its turn still running.
  rig.patch("turn-a", 1)
  assert.deepEqual(rig.states(), ["start"])
  assert.equal(env.timers(), 0)
  rig.patch(null, 1)
  assert.deepEqual(rig.states(), ["start", "done"])
})

test("a re-join after the turn ended says done once restore shows none", () => {
  const rig = turn(null)
  rig.patch("turn-a", 3)
  rig.disconnect()
  rig.rejoin()
  rig.patch(null, 1)
  assert.deepEqual(rig.states(), ["start", "done"])
})

test("a re-join that restore never answers is judged after a while", () => {
  const rig = turn(null)
  const env = rig.env
  rig.patch("turn-a", 3)
  rig.disconnect()
  rig.rejoin()
  assert.deepEqual(rig.states(), ["start"])
  env.fireTimers()
  assert.deepEqual(rig.states(), ["start", "done"])
})

// "Send" gives its place to "Stop": whoever had the focus on it keeps it.
function sending({focusOnSend, touch}) {
  environment()
  globalThis.window.matchMedia = (query) => ({media: query, matches: query === TOUCH_QUERY && touch})
  const def = load("HOOK_COMPOSER")
  const form = listeners()
  const send = {id: "pk-agent-send"}
  let focused = 0
  const el = {
    addEventListener() {},
    focus() { focused++ },
    form: {
      addEventListener: form.add,
      querySelector: (selector) => (selector === "#pk-agent-send" ? send : null)
    }
  }
  globalThis.document.activeElement = focusOnSend ? send : el
  Object.assign(Object.create(def), {el, handleEvent() {}}).mounted()
  form.fire("submit")
  return focused
}

test("a send from the focused Send button moves the focus to the text", () => {
  assert.equal(sending({focusOnSend: true, touch: false}), 1)
})

test("a send leaves the focus alone when it was not on Send, or on a touch screen", () => {
  assert.equal(sending({focusOnSend: false, touch: false}), 0)
  assert.equal(sending({focusOnSend: true, touch: true}), 0)
})
