# Claude Review — PR #24

- **Reviewer:** Claude Opus 5.6
- **PR title:** Fit the chat panel to a phone and to a host's own header
- **Author:** timujinne
- **Date reviewed:** 2027-01-01, on `phoenix_kit` 3.15.0
- **Head reviewed:** `c768cb7`; merged as `e89beeb`

**Verdict:** merged as it is, no findings. The layout was reviewed by reading it and through the tests;
it was not looked at in a browser again (the PR lists what was measured in headless Chrome, and what
was not: a real phone, Safari, Firefox).

## Checked, fine

- **No host sees a change it did not ask for:** `--pk-agent-top` falls back to `4rem`, which is the
  height core 3.15's layout still uses for its dock column.
- **The growing field.** `fit()` measures only where the browser has no `field-sizing`. The form keeps
  its height meanwhile, so the feed does not move. The observer compares widths, so the height the
  hook sets does not call it again, and it is disconnected in `destroyed()`. The textarea is
  `phx-update="ignore"`, so a patch does not take the height off.
- **The settings region** may now shrink (`shrink` with `overflow-y-auto`), so the composer stays.
- **"Send" and "Stop"** have an `aria-label`, so the button keeps its name where the caption is hidden.
- **Catalogues:** only line references moved. They were extracted once more after the three merges.
