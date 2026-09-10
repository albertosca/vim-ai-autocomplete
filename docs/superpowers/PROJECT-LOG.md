# Project Log

## 2026-09-10 — Decisão: the ghost never draws outside the insert session, and no default key may start with ESC

Two field bugs reported while writing markdown, both root-caused in a real pty before any fix.

**Suggestions were "accepted" without Tab, in Vim and in Neovim alike.** Nothing was accepted: turning alternatives on claimed `<M-.>` / `<M-,>`, which makes `ESC`+char one key (Vim declares the termcode, Neovim decodes Alt natively) — and the two chars were `,` (the default leader) and `.` (repeat). Measured: `<Esc>` then `,` left `mode()` at `i` in both editors, `<Esc>` alone left it at `n`; a `dd` typed afterwards was written into the buffer as text. The default cycle keys are now `<C-g>n` / `<C-g>p`; Alt keys stay available as an explicit opt-in.

**The grey text stayed on screen for good, only in Vim.** Two independent defects: the response handler had no way to know the insert session had ended (on an empty line — the blank between two paragraphs — `<Esc>` changes neither line nor column, so the cursor guard passed and the ghost was drawn in normal mode, where nothing clears it); and Vim's `ClearSuggestion` removed props from the line number recorded at show time, while a text property moves with its line, so any drift orphaned it permanently. Neovim swept the whole namespace and never showed the second half. Now `InsertLeavePre` bumps the request generation (every in-flight answer is stale on arrival) and both sides clear by the bufnr recorded at show time.

**`,pt` became buffer-local**, because `g:vim_ai_autocomplete_disabled_filetypes` arrived with it: with markdown off by filetype, a global-only toggle could never turn it back on there.
→ no spec/plan — reported bugs, fixed directly under `superpowers:systematic-debugging`.
