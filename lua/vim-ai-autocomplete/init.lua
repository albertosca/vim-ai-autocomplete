local ghost_text = require('vim-ai-autocomplete.ghost_text')
local request = require('vim-ai-autocomplete.request')
local keymaps = require('vim-ai-autocomplete.keymaps')
local models = require('vim-ai-autocomplete.models')

local M = {}

local timer = nil

local function on_timer()
  timer = nil
  ghost_text.clear_suggestion()
  if vim.fn.mode() ~= 'i' then
    return
  end
  request.request_completion()
end

-- If the cursor moved away from where the suggestion was shown (e.g. arrow
-- keys to review the text before accepting), the suggestion is stale --
-- accepting it as is would insert the wrong text at the wrong position. Same
-- fix as on the Vim side (commit 84a2975). Clears unconditionally, even with
-- auto_trigger off -- this is about correctness, not about asking for a new
-- suggestion.
-- Whether the automatic debounce may run in the CURRENT buffer, in this
-- order: the buffer's own answer (what ,pt writes) first, then the filetype
-- rule, then the global default. The filetype list exists because a global
-- switch is the wrong shape for "never in markdown": prose keeps a
-- suggestion on screen almost all the time, and turning the plugin off by
-- hand every time a .md is opened is exactly the chore the rule replaces.
-- vim.g.vim_ai_autocomplete_disabled_filetypes holds filetype names, e.g.
-- { 'markdown', 'gitcommit' }.
function M.auto_trigger_enabled()
  local buffer_answer = vim.b.vim_ai_autocomplete_auto_trigger
  if buffer_answer ~= nil then
    return buffer_answer ~= 0 and buffer_answer ~= false
  end
  -- whatever the user wrote, not necessarily a list
  local disabled = vim.g.vim_ai_autocomplete_disabled_filetypes
  if type(disabled) == 'table' then
    for _, ft in ipairs(disabled) do
      if ft == vim.bo.filetype then
        return false
      end
    end
  end
  local auto_trigger = vim.g.vim_ai_autocomplete_auto_trigger
  return not (auto_trigger ~= nil and auto_trigger == 0)
end

function M.trigger()
  if ghost_text.is_visible() then
    local sug_lnum, sug_col = ghost_text.suggestion_position()
    if vim.fn.line('.') ~= sug_lnum or vim.fn.col('.') ~= sug_col then
      ghost_text.clear_suggestion()
    end
  end
  if not M.auto_trigger_enabled() then
    return
  end
  if timer then
    timer:stop()
    timer:close()
  end
  timer = vim.defer_fn(on_timer, 600)
end

-- opts (optional): {models = model_list, auto_trigger = boolean}. Sugar over
-- the very same vim.g.* variables -- never a parallel config path. Anyone
-- setting vim.g directly keeps working identically; opts is just a more
-- idiomatic way (lazy.nvim opts={} style) of writing the same thing.
-- setup() with no argument behaves exactly as before.
function M.setup(opts)
  opts = opts or {}
  if opts.models ~= nil then
    vim.g.vim_ai_autocomplete_models = opts.models
  end
  if opts.auto_trigger ~= nil then
    vim.g.vim_ai_autocomplete_auto_trigger = opts.auto_trigger and 1 or 0
  end
  if opts.alternatives ~= nil then
    vim.g.vim_ai_autocomplete_alternatives = opts.alternatives
  end
  if opts.cycle_next ~= nil then
    vim.g.vim_ai_autocomplete_cycle_next = opts.cycle_next
  end
  if opts.cycle_prev ~= nil then
    vim.g.vim_ai_autocomplete_cycle_prev = opts.cycle_prev
  end

  if vim.g.vim_ai_autocomplete_auto_trigger == nil then
    vim.g.vim_ai_autocomplete_auto_trigger = 1
  end

  keymaps.setup_tab_wrap()
  vim.keymap.set('i', '<C-]>', keymaps.dismiss, { expr = true, silent = true, desc = 'vim-ai-autocomplete: dismiss suggestion' })

  -- issue #3: alternatives are off by default (each one is a paid call), and
  -- the cycle keys are only claimed when the feature is on -- <M-.>/<M-,>
  -- stay untouched otherwise.
  -- The defaults are <C-g>n / <C-g>p -- ordinary keys, no ESC in them.
  -- <M-.>/<M-,> used to be the defaults: Neovim decodes Alt natively, so
  -- ESC+char arriving within ttimeoutlen IS <M-char> to it, and the two
  -- chars chosen were "," (the default leader) and "." (repeat) -- the two
  -- most pressed keys right after an <Esc>. Measured in a real pty on
  -- 2026-09-10, here and on the Vim side alike: with the feature on, <Esc>
  -- followed by "," left mode() at "i" -- the <Esc> was swallowed, the user
  -- stayed in insert mode believing they had left it, and every following
  -- keystroke landed in the buffer as text. Alt keys still work when asked
  -- for explicitly through cycle_next/cycle_prev (on macOS that needs
  -- iTerm's "Option key: Esc+"; the default "Normal" mode types "≥" for
  -- Option+., measured 2026-09-02) -- they are just no longer the default.
  local alternatives = vim.g.vim_ai_autocomplete_alternatives
  if type(alternatives) == 'number' and alternatives >= 2 then
    local next_key = vim.g.vim_ai_autocomplete_cycle_next or '<C-g>n'
    local prev_key = vim.g.vim_ai_autocomplete_cycle_prev or '<C-g>p'
    vim.keymap.set('i', next_key, function() require('vim-ai-autocomplete.request').cycle_suggestion(1) end,
      { silent = true, desc = 'vim-ai-autocomplete: next alternative' })
    vim.keymap.set('i', prev_key, function() require('vim-ai-autocomplete.request').cycle_suggestion(-1) end,
      { silent = true, desc = 'vim-ai-autocomplete: previous alternative' })
  end

  -- ,pt does not depend on an API key (it only toggles the automatic
  -- debounce) -- always registered, unlike ,pr (2+ active models only).
  vim.keymap.set('n', '<leader>pt', keymaps.toggle_auto_trigger, { silent = true, desc = 'vim-ai-autocomplete: toggle auto-trigger' })

  local active_models = models.active_models()
  keymaps.setup_provider_toggle(active_models)

  if #active_models >= 2 then
    vim.keymap.set('n', '<leader>pm', keymaps.open_model_picker, { silent = true, desc = 'vim-ai-autocomplete: pick model' })
  end

  local all_models = vim.g.vim_ai_autocomplete_models or models.default_models()
  local default_name = models.resolve_default_model(all_models, active_models)
  if vim.g.vim_ai_autocomplete_provider == nil and default_name then
    vim.g.vim_ai_autocomplete_provider = default_name
  end

  local group = vim.api.nvim_create_augroup('vim_ai_autocomplete', { clear = true })
  vim.api.nvim_create_autocmd('CursorMovedI', { group = group, callback = M.trigger })
  vim.api.nvim_create_autocmd('InsertLeavePre', {
    group = group,
    callback = function()
      ghost_text.clear_suggestion()
      request.invalidate_in_flight()
    end,
  })
end

return M
