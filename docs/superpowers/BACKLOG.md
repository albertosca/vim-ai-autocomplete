# Backlog

Deliberately deferred work. An item leaves this file when it becomes a spec, a
plan, a PROJECT-LOG entry — or when a direct fix resolves it (close it in the
same commit as the fix).

## 2026-09-01 — Stale ghost suggestion survives line deletion

Found live during vim-ai-follower's visual QA battery (Check 6), in Alberto's
real nvim: after typing `results_array` the plugin showed a ghost continuation
(`_arra`) as virtual text; the user then deleted the line, and the ghost STAYED
rendered on the now-empty line. Evidence captured over RPC at the time: buffer
line 5 was `''` while namespace `vim_ai_autocomplete` still held
`virt_text=[['_arra', 'Comment']]` anchored there. Because virtual text is not
buffer content, `:w` saves none of it — to the user it reads as "text nvim
didn't notice", which is exactly how it was reported.

Fix direction: invalidate/clear the ghost extmark on buffer-changing events
that remove or rewrite its anchor line (TextChanged/TextChangedI or
nvim_buf_attach on_lines), not only on the accept/dismiss paths. Repro:
trigger a ghost, `dd` the line, ghost must disappear.

## 2026-09-03 — GitHub issue #1 is deliberate bait, leave it open

"Add a new pluggable model family (OpenAI, Mistral, Groq, Ollama...)" (open,
`enhancement`/`help wanted`/`good first issue`) is left open on purpose as an
entry point for outside contributors — the `family.lua`/family-dispatch
architecture (Gemini/Claude/DeepSeek today) already makes it a genuinely
approachable first PR. Not a task for Alberto to pick up himself; don't close
or claim it without an external contributor showing up first.

## 2026-09-03 — Execute the vim-ai-autocomplete launch plan (zero spend)

Repo is a solid showcase already (bilingual README, CI+lint badges green,
MIT, 5 install paths documented, demo GIF, topics/description set,
`CONTRIBUTING.md`) but traction is near zero (1 star — Alberto's own, 0
forks) because the launch plan researched 2026-07-23 was never executed
beyond the GIF. Full plan lives in memory
([[project-vim-ai-autocomplete-launch-plan]], global scope
`-Users-albertosca--vim-runtime`) — transcribed here so it has a durable home
a plan/spec cycle can pick up:

**Phase 1 (ready now, zero risk):**
- [x] GitHub topics added (`neovim`, `vim`, `vim-plugin`, `neovim-plugin`, `autocomplete`, `ai`, `lua`)
- [x] Repo description set
- [x] Demo GIF in README (VHS, real Gemini call)
- [ ] Dotfyle submission (dotfyle.com/neovim/plugins/add) — needs Alberto's own GitHub OAuth login, cannot be automated
- [ ] Neovim Discourse, category "Showcase" — architecture-focused post (FIM prompting, redundancy detection, Treesitter+LSP), GIF, repo link up top
- [ ] r/neovim — Alberto must read the sidebar rules himself first (scraping was blocked); flair "Plugin"/"Show and Tell" required

**Phase 2 (a few days after Phase 1 feedback):**
- [ ] r/vim — lead with "Vim side is pure Vimscript + native Vim9 textprop", be upfront about the external paid API dependency; don't cross-post same-day as r/neovim
- [ ] Show HN — one shot only (HN penalizes reposts), title "Show HN: vim-ai-autocomplete – ghost-text AI completion for Vim and Neovim", credit `minuet-ai.nvim`/`copilot.vim` inspiration, needs Alberto available to answer comments within the first hours

**Phase 3 (repo age gate already cleared — created 2026-07-23, now well past 1 week):**
- [ ] `awesome-neovim` PR — title exactly `Add albertosca/vim-ai-autocomplete`, one plugin per PR, no emoji, run `./scripts/readme-check.sh` first

**Not researched / low priority:** Twitter/X thread with the GIF; vimawesome.com skipped on purpose (looked abandoned since 2023).

Zero-spend constraint holds throughout — every channel above is free submission/posting, no paid promotion.
