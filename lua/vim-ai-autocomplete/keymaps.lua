local models = require('vim-ai-autocomplete.models')
local family = require('vim-ai-autocomplete.family')
local ghost_text = require('vim-ai-autocomplete.ghost_text')

local M = {}

local tab_fallback = { rhs = '\t', is_expr = false, callback = nil }

-- Mappings backed by a Lua callback (e.g. blink.cmp's "jump to the next
-- snippet placeholder or fall back to a normal Tab") have no classic 'rhs' --
-- reading it with a default covers both shapes, same fallback as the Vim
-- side.
function M.setup_tab_wrap()
  local original = vim.fn.maparg('<Tab>', 'i', false, true)
  if original and original.lhs then
    tab_fallback.rhs = original.rhs or '\t'
    tab_fallback.is_expr = original.expr == 1
    tab_fallback.callback = original.callback
  end
  vim.keymap.set('i', '<Tab>', M.tab_handler, { expr = true, silent = true })
end

function M.tab_handler()
  if ghost_text.is_visible() then
    return ghost_text.accept()
  end
  if tab_fallback.callback then
    local result = tab_fallback.callback()
    return tab_fallback.is_expr and result or ''
  end
  if tab_fallback.is_expr then
    return vim.api.nvim_eval(tab_fallback.rhs)
  end
  return tab_fallback.rhs
end

-- Dismisses the suggestion WITHOUT leaving insert mode. This used to live in
-- an <Esc> wrap that swallowed the key whenever a suggestion was visible: the
-- user pressed <Esc> to leave insert mode, stayed in insert mode, and the
-- following keystrokes landed in the buffer as text (reproduced while writing
-- markdown, where a suggestion is visible almost all the time). One key
-- cannot carry two meanings when the user has no way to predict which one
-- applies, so <Esc> is plain <Esc> again -- the suggestion is cleared by the
-- InsertLeavePre autocmd -- and dismiss-without-leaving got a key of its own.
-- <C-]> is the same choice copilot.vim makes for dismissing a suggestion.
function M.dismiss()
  ghost_text.clear_suggestion()
  return ''
end

-- Buffer-local on purpose: with a filetype rule turning markdown off, a
-- global-only toggle could never turn it back on there -- the rule would win
-- again on the very next keystroke. The global variable stays the default
-- for every buffer that has not answered for itself.
function M.toggle_auto_trigger()
  local new_value = require('vim-ai-autocomplete').auto_trigger_enabled() and 0 or 1
  vim.b.vim_ai_autocomplete_auto_trigger = new_value
  vim.notify('vim-ai-autocomplete: auto-trigger ' .. (new_value == 1 and 'on' or 'off') .. ' in this buffer')
end

-- Generalises the key check -- fires a cheap call against the model just
-- switched to; on error it only WARNS, it no longer reverts to the previous
-- model (it used to revert automatically; changed on request 2026-07-22, "I
-- want to be able to cycle freely", e.g. pressing ,pr repeatedly to try the
-- next models even after a credit warning, without having to switch back by
-- hand).
function M.on_model_key_check_exit(checked_name, chunks)
  local message = family.extract_api_error_message(table.concat(chunks, ''))
  if not message then
    return
  end
  vim.notify(string.format('vim-ai-autocomplete (%s): %s', checked_name, message), vim.log.levels.WARN)
end

function M.check_model_key(name)
  local model = models.find_model_by_name(models.active_models(), name)
  if not model then
    return
  end
  local api_key = vim.fn.getenv(model.api_key_env)
  local handler = family.family_handler(model.family)
  local cmd = handler.build_command({ before = 'hi', after = '' }, model.model_id, api_key)
  local chunks = {}
  vim.system(cmd, { text = true }, function(result)
    if result.stdout then
      table.insert(chunks, result.stdout)
    end
    vim.schedule(function()
      M.on_model_key_check_exit(name, chunks)
    end)
  end)
end

function M.select_model(name)
  local active = models.active_models()
  local model = models.find_model_by_name(active, name)
  if not model then
    vim.notify('vim-ai-autocomplete: model "' .. name .. '" does not exist or is not active (no API key)', vim.log.levels.ERROR)
    return
  end
  vim.g.vim_ai_autocomplete_provider = name
  vim.notify('vim-ai-autocomplete: provider is now ' .. name)
  M.check_model_key(name)
end

function M.toggle_provider()
  local active = models.active_models()
  local names = {}
  for _, m in ipairs(active) do
    table.insert(names, m.name)
  end
  local idx = 0
  for i, n in ipairs(names) do
    if n == vim.g.vim_ai_autocomplete_provider then
      idx = i
    end
  end
  local next_idx = (idx % #names) + 1
  vim.g.vim_ai_autocomplete_provider = names[next_idx]
  vim.notify('vim-ai-autocomplete: provider is now ' .. vim.g.vim_ai_autocomplete_provider)
  M.check_model_key(vim.g.vim_ai_autocomplete_provider)
end

function M.complete_model_names(arglead)
  local active = models.active_models()
  local result = {}
  for _, m in ipairs(active) do
    if m.name:sub(1, #arglead) == arglead then
      table.insert(result, m.name)
    end
  end
  return result
end

-- active_models: the ALREADY FILTERED list (see models.active_models()) --
-- registers ,pr and :VimAiAutocompleteModel only with 2+ active models, same
-- rule as the Vim side. <leader>pr, not <leader>ap/<leader>pv -- same
-- collisions already documented on the Vim/minuet side.
function M.setup_provider_toggle(active_models)
  if #active_models >= 2 then
    vim.keymap.set('n', '<leader>pr', M.toggle_provider, { silent = true, desc = 'vim-ai-autocomplete: toggle provider' })
    vim.api.nvim_create_user_command('VimAiAutocompleteModel', function(opts)
      M.select_model(opts.args)
    end, {
      nargs = 1,
      complete = function(arglead) return M.complete_model_names(arglead) end,
    })
  end
end

-- Neovim picker: a floating window of the active model names, mirroring the
-- Vim side's popup_menu (field complaint 2026-08-26: vim.ui.select without a
-- UI plugin is a bare numbered cmdline prompt -- uglier and slower than
-- Vim's). j/k move, <CR> selects the cursor line, <Esc>/q close. The three
-- pieces (open/confirm/close) are separate so the selection logic is
-- testable headlessly, same shape as the Vim side's OnModelPicked.
local picker = { win = nil, names = nil }

function M.picker_window()
  if picker.win and vim.api.nvim_win_is_valid(picker.win) then
    return picker.win
  end
  return nil
end

function M.close_model_picker()
  if picker.win and vim.api.nvim_win_is_valid(picker.win) then
    vim.api.nvim_win_close(picker.win, true)
  end
  picker.win, picker.names = nil, nil
end

function M.confirm_model_picker()
  local win = M.picker_window()
  if not win then
    return
  end
  local idx = vim.api.nvim_win_get_cursor(win)[1]
  local name = picker.names and picker.names[idx]
  M.close_model_picker()
  if name then
    M.select_model(name)
  end
end

function M.open_model_picker()
  M.close_model_picker()
  local active = models.active_models()
  local names = {}
  local width = 12
  for _, m in ipairs(active) do
    table.insert(names, m.name)
    width = math.max(width, #m.name + 2)
  end
  if #names == 0 then
    return
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, names)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = 'wipe'
  picker.win = vim.api.nvim_open_win(buf, true, {
    relative = 'cursor', row = 1, col = 0,
    width = width, height = #names,
    style = 'minimal', border = 'rounded',
    title = ' pick a model ', title_pos = 'center',
  })
  picker.names = names
  vim.wo[picker.win].cursorline = true
  local opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set('n', '<CR>', M.confirm_model_picker, opts)
  vim.keymap.set('n', '<Esc>', M.close_model_picker, opts)
  vim.keymap.set('n', 'q', M.close_model_picker, opts)
end

return M
