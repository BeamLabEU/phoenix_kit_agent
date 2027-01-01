# Claude Review — PR #23

- **Reviewer:** Claude Opus 5.6
- **PR title:** Tell the page when the chat panel is closed
- **Author:** timujinne
- **Date reviewed:** 2027-01-01, on `phoenix_kit` 3.15.0
- **Head reviewed:** `3a5e564`; merged as `06b7796`

**Verdict:** merged, with one fix on top.

## Finding

1. **BUG - MEDIUM (fixed) — a panel closed by a script could open again by itself.** The PR promises
   that a close told to the page holds. The server does not hear of a close by a script, so its
   `open?` stays `true`, and every `store/1` sends that to the browser. The hook took it
   (`this.open = patch.open`), and the next patch put `pk-dock-open` back on `<body>`. The list of
   chats is in the page's header, so this is easy to reach: a host script closes the panel, the user
   archives the current chat from the list, and the panel opens over the host's page. A failed upload
   that ends after the close does the same (`drop_fresh/2`).
   In `.DockState`, `open` now follows the class on `<body>` whenever it changes, and the server's
   "open" counts only while the class is there. Opening by the user works in either order (the class
   first or the server's answer first). What the browser remembers is unchanged. Two tests in
   `hooks.test.mjs`; the one for the bug fails on the PR's code.

## Checked, fine

- One event per close: the observer compares with the last state seen, and a class taken off and put
  back before it runs is no close.
- The observer is disconnected in `destroyed()`, so removing the widget sends nothing.
- The close button sets `open` before its JS command runs, so a patch in between does not undo it.
