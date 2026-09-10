local ghost_text = require('vim-ai-autocomplete.ghost_text')

describe("vim-ai-autocomplete.request.request_completion (vim.system mocked)", function()
  local buf, original_system, captured_cmd

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    ghost_text.clear_suggestion()
    vim.g.vim_ai_autocomplete_models = nil
    vim.g.vim_ai_autocomplete_provider = nil
    vim.fn.setenv('GEMINI_API_KEY', 'test-key')
    vim.fn.setenv('ANTHROPIC_API_KEY', vim.NIL)
    package.loaded['vim-ai-autocomplete.request'] = nil
    original_system = vim.system
  end)

  after_each(function()
    vim.system = original_system
    ghost_text.clear_suggestion()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("builds the right command and shows the suggestion once the response arrives", function()
    vim.system = function(cmd, _, on_exit)
      captured_cmd = cmd
      on_exit({ code = 0, stdout = vim.json.encode({ candidates = { { content = { parts = { { text = 'x):\n    return x' } } } } } }) })
    end
    local request = require('vim-ai-autocomplete.request')

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def foo()' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)

    assert.is_not_nil(string.find(table.concat(captured_cmd, ' '), 'gemini%-3%.1%-flash%-lite'))
    assert.is_true(ghost_text.is_visible())
  end)

  it("with no API key configured: makes no request at all", function()
    vim.fn.setenv('GEMINI_API_KEY', vim.NIL)
    local called = false
    vim.system = function() called = true end
    local request = require('vim-ai-autocomplete.request')

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def foo()' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()

    assert.is_false(called)
  end)
end)

describe("vim-ai-autocomplete.request alternatives cycling (issue #3, vim.system mocked)", function()
  local buf, original_system

  local function gemini_body(texts)
    local candidates = {}
    for _, t in ipairs(texts) do
      table.insert(candidates, { content = { parts = { { text = t } } } })
    end
    return vim.json.encode({ candidates = candidates })
  end

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    ghost_text.clear_suggestion()
    vim.g.vim_ai_autocomplete_models = nil
    vim.g.vim_ai_autocomplete_provider = nil
    vim.g.vim_ai_autocomplete_alternatives = nil
    vim.fn.setenv('GEMINI_API_KEY', 'test-key')
    vim.fn.setenv('ANTHROPIC_API_KEY', vim.NIL)
    package.loaded['vim-ai-autocomplete.request'] = nil
    original_system = vim.system
  end)

  after_each(function()
    vim.system = original_system
    vim.g.vim_ai_autocomplete_alternatives = nil
    ghost_text.clear_suggestion()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("feature off: the request body carries no candidateCount (unchanged behavior)", function()
    local captured
    vim.system = function(cmd, _, on_exit)
      captured = cmd[#cmd]
      on_exit({ code = 0, stdout = gemini_body({ 'x' }) })
    end
    local request = require('vim-ai-autocomplete.request')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def foo()' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)
    assert.is_nil(vim.json.decode(captured).generationConfig)
    assert.are.equal(0, ghost_text.alternatives_count())
  end)

  it("N=3 on a gemini model that opted in: one request asks for 3 candidates and all cycle through the pipeline", function()
    vim.g.vim_ai_autocomplete_alternatives = 3
    vim.g.vim_ai_autocomplete_models = {
      { name = 'gemini', family = 'gemini', model_id = 'x', api_key_env = 'GEMINI_API_KEY', candidates_per_request = 3 },
    }
    local captured
    vim.system = function(cmd, _, on_exit)
      captured = cmd[#cmd]
      on_exit({ code = 0, stdout = gemini_body({ 'a, b)', 'x' }) })
    end
    local request = require('vim-ai-autocomplete.request')
    -- 'def sum(' with the auto-paired ')' after the cursor: candidate 1 closes
    -- it (its ')' is trimmed from display, the real one stays), candidate 2
    -- does not -- per-candidate post-processing, as the issue requires.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum()' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)

    assert.are.equal(3, vim.json.decode(captured).generationConfig.candidateCount)
    assert.are.equal(2, ghost_text.alternatives_count())
    assert.are.same({ 'a, b' }, ghost_text.current_suggestion())
    request.cycle_suggestion(1)
    assert.are.same({ 'x' }, ghost_text.current_suggestion())
    request.cycle_suggestion(1)
    assert.are.same({ 'a, b' }, ghost_text.current_suggestion(), 'wraps around')
  end)

  it("gemini WITHOUT the opt-in stays lazy: no candidateCount, one extra request per cycle", function()
    -- the measured default: gemini-3.1-flash-lite rejects candidateCount > 1
    -- ("Multiple candidates is not enabled for this model", 2026-09-01), so
    -- without candidates_per_request in the model entry the batch field must
    -- never be sent.
    vim.g.vim_ai_autocomplete_alternatives = 2
    local calls, captured = 0, nil
    local replies = { gemini_body({ 'a, b)' }), gemini_body({ '*args)' }) }
    vim.system = function(cmd, _, on_exit)
      calls = calls + 1
      captured = cmd[#cmd]
      on_exit({ code = 0, stdout = replies[math.min(calls, #replies)] })
    end
    local request = require('vim-ai-autocomplete.request')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum(' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)
    assert.is_nil(vim.json.decode(captured).generationConfig)
    assert.are.equal(1, ghost_text.alternatives_count())
    request.cycle_suggestion(1)
    vim.wait(200, function() return ghost_text.alternatives_count() == 2 end, 10)
    assert.are.equal(2, calls)
    assert.are.same({ '*args)' }, ghost_text.current_suggestion())
  end)

  it("anthropic lazy: cycling past the end fetches ONE more request, then wraps", function()
    vim.g.vim_ai_autocomplete_alternatives = 2
    vim.fn.setenv('ANTHROPIC_API_KEY', 'test-key')
    vim.fn.setenv('GEMINI_API_KEY', vim.NIL)
    local calls = 0
    local replies = {
      vim.json.encode({ content = { { type = 'text', text = 'a, b)' } } }),
      vim.json.encode({ content = { { type = 'text', text = '*args)' } } }),
    }
    vim.system = function(_, _, on_exit)
      calls = calls + 1
      on_exit({ code = 0, stdout = replies[math.min(calls, #replies)] })
    end
    local request = require('vim-ai-autocomplete.request')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum(' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)

    assert.are.equal(1, calls, 'anthropic prefetches nothing (1 candidate per request)')
    assert.are.equal(1, ghost_text.alternatives_count())

    request.cycle_suggestion(1)
    vim.wait(200, function() return ghost_text.alternatives_count() == 2 end, 10)
    assert.are.equal(2, calls, 'first cycle past the end fetches lazily')
    assert.are.same({ '*args)' }, ghost_text.current_suggestion())

    request.cycle_suggestion(1)
    assert.are.equal(2, calls, 'N reached: cycling only wraps, no more requests')
    assert.are.same({ 'a, b)' }, ghost_text.current_suggestion())
  end)

  it("anthropic lazy duplicate: an identical lazy result is not added twice", function()
    vim.g.vim_ai_autocomplete_alternatives = 3
    vim.fn.setenv('ANTHROPIC_API_KEY', 'test-key')
    vim.fn.setenv('GEMINI_API_KEY', vim.NIL)
    local calls = 0
    vim.system = function(_, _, on_exit)
      calls = calls + 1
      on_exit({ code = 0, stdout = vim.json.encode({ content = { { type = 'text', text = 'same)' } } }) })
    end
    local request = require('vim-ai-autocomplete.request')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum(' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)

    request.cycle_suggestion(1)
    vim.wait(100, function() return calls == 2 end, 10)
    assert.are.equal(1, ghost_text.alternatives_count(), 'duplicate collapsed')
    assert.are.same({ 'same)' }, ghost_text.current_suggestion())
  end)

  it("cycle_suggestion with the feature off is a silent no-op", function()
    vim.system = function(_, _, on_exit)
      on_exit({ code = 0, stdout = gemini_body({ 'x' }) })
    end
    local request = require('vim-ai-autocomplete.request')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def foo()' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    request.request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)
    request.cycle_suggestion(1)
    assert.are.same({ 'x' }, ghost_text.current_suggestion())
  end)
end)


describe("vim-ai-autocomplete.request in-flight marker (issue #4, vim.system mocked)", function()
  local buf, original_system
  local pending_ns = vim.api.nvim_create_namespace('vim_ai_autocomplete_pending')

  local function marks()
    return vim.api.nvim_buf_get_extmarks(buf, pending_ns, 0, -1, {})
  end

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    ghost_text.clear_pending()
    ghost_text.clear_suggestion()
    vim.g.vim_ai_autocomplete_models = nil
    vim.g.vim_ai_autocomplete_provider = nil
    vim.g.vim_ai_autocomplete_pending_delay_ms = 20
    vim.fn.setenv('GEMINI_API_KEY', 'test-key')
    vim.fn.setenv('ANTHROPIC_API_KEY', vim.NIL)
    package.loaded['vim-ai-autocomplete.request'] = nil
    original_system = vim.system
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum(' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
  end)

  after_each(function()
    vim.system = original_system
    vim.g.vim_ai_autocomplete_pending_delay_ms = nil
    ghost_text.clear_pending()
    ghost_text.clear_suggestion()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  local body = vim.json.encode({ candidates = { { content = { parts = { { text = 'a, b)' } } } } } })

  it("a slow request shows the marker after the delay and clears it when the answer lands", function()
    local finish
    vim.system = function(_, _, on_exit) finish = function() on_exit({ code = 0, stdout = body }) end end
    require('vim-ai-autocomplete.request').request_completion()
    vim.wait(300, function() return ghost_text.is_pending() end, 10)
    assert.are.equal(1, #marks(), 'marker while in flight')
    finish()
    vim.wait(300, function() return ghost_text.is_visible() end, 10)
    assert.are.same({}, marks(), 'marker gone once the suggestion shows')
  end)

  it("a fast request never shows the marker", function()
    vim.g.vim_ai_autocomplete_pending_delay_ms = 150
    vim.system = function(_, _, on_exit) on_exit({ code = 0, stdout = body }) end
    require('vim-ai-autocomplete.request').request_completion()
    vim.wait(300, function() return ghost_text.is_visible() end, 10)
    vim.wait(250, function() return ghost_text.is_pending() end, 10)
    assert.are.same({}, marks())
  end)

  it("a stale answer (cursor moved) clears the marker without showing anything", function()
    local finish
    vim.system = function(_, _, on_exit) finish = function() on_exit({ code = 0, stdout = body }) end end
    require('vim-ai-autocomplete.request').request_completion()
    vim.wait(300, function() return ghost_text.is_pending() end, 10)
    vim.api.nvim_win_set_cursor(0, { 1, 4 })
    finish()
    vim.wait(100, function() return not ghost_text.is_pending() end, 10)
    assert.are.same({}, marks())
    assert.is_false(ghost_text.is_visible())
  end)

  it("a failed request clears the marker too", function()
    local finish
    vim.system = function(_, _, on_exit) finish = function() on_exit({ code = 7, stdout = '' }) end end
    require('vim-ai-autocomplete.request').request_completion()
    vim.wait(300, function() return ghost_text.is_pending() end, 10)
    finish()
    vim.wait(100, function() return not ghost_text.is_pending() end, 10)
    assert.are.same({}, marks())
  end)
end)

describe("vim-ai-autocomplete.request completion menu awareness (issue #2)", function()
  local buf, original_system, original_pumvisible

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    ghost_text.clear_pending()
    ghost_text.clear_suggestion()
    vim.g.vim_ai_autocomplete_models = nil
    vim.g.vim_ai_autocomplete_provider = nil
    vim.fn.setenv('GEMINI_API_KEY', 'test-key')
    vim.fn.setenv('ANTHROPIC_API_KEY', vim.NIL)
    package.loaded['vim-ai-autocomplete.request'] = nil
    original_system = vim.system
    original_pumvisible = vim.fn.pumvisible
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum(' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
  end)

  after_each(function()
    vim.system = original_system
    vim.fn.pumvisible = original_pumvisible
    ghost_text.clear_pending()
    ghost_text.clear_suggestion()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  local body = vim.json.encode({ candidates = { { content = { parts = { { text = 'a, b)' } } } } } })

  it("completion_menu_visible follows the native popup", function()
    local request = require('vim-ai-autocomplete.request')
    vim.fn.pumvisible = function() return 0 end
    assert.is_false(request.completion_menu_visible())
    vim.fn.pumvisible = function() return 1 end
    assert.is_true(request.completion_menu_visible())
  end)

  it("a menu open when the request would fire: no request at all", function()
    local calls = 0
    vim.system = function(_, _, on_exit) calls = calls + 1; on_exit({ code = 0, stdout = body }) end
    vim.fn.pumvisible = function() return 1 end
    require('vim-ai-autocomplete.request').request_completion()
    vim.wait(100, function() return calls > 0 end, 10)
    assert.are.equal(0, calls)
    assert.is_false(ghost_text.is_visible())
  end)

  it("a menu that opened while the request was in flight: the answer is dropped, not rendered", function()
    local finish
    vim.system = function(_, _, on_exit) finish = function() on_exit({ code = 0, stdout = body }) end end
    vim.fn.pumvisible = function() return 0 end
    require('vim-ai-autocomplete.request').request_completion()
    vim.fn.pumvisible = function() return 1 end
    finish()
    vim.wait(100, function() return ghost_text.is_visible() end, 10)
    assert.is_false(ghost_text.is_visible())
    assert.is_false(ghost_text.is_pending(), 'the in-flight marker is cleared too')
  end)
end)


describe("vim-ai-autocomplete.request debug log", function()
  local buf, original_system, path

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    ghost_text.clear_suggestion()
    vim.g.vim_ai_autocomplete_models = nil
    vim.g.vim_ai_autocomplete_provider = nil
    vim.fn.setenv('GEMINI_API_KEY', 'test-key')
    vim.fn.setenv('ANTHROPIC_API_KEY', vim.NIL)
    package.loaded['vim-ai-autocomplete.request'] = nil
    original_system = vim.system
    path = vim.fn.tempname()
    vim.g.vim_ai_autocomplete_debug_log = path
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum(' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
  end)

  after_each(function()
    vim.system = original_system
    vim.g.vim_ai_autocomplete_debug_log = nil
    vim.fn.delete(path)
    ghost_text.clear_suggestion()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("records every response with its generation, status and body head", function()
    vim.system = function(_, _, on_exit)
      on_exit({ code = 0, stdout = vim.json.encode({ candidates = { { content = { parts = { { text = 'a, b)' } } } } } }) })
    end
    require('vim-ai-autocomplete.request').request_completion()
    vim.wait(200, function() return ghost_text.is_visible() end, 10)
    local lines = vim.fn.readfile(path)
    assert.are.equal(1, #lines)
    assert.is_truthy(lines[1]:find('gen=1/1 status=0 len=', 1, true))
    assert.is_truthy(lines[1]:find('current', 1, true))
  end)
end)

describe("vim-ai-autocomplete.request answers that land after the insert session", function()
  local buf, original_system
  local body = vim.json.encode({ candidates = { { content = { parts = { { text = 'a, b)' } } } } } })

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    ghost_text.clear_pending()
    ghost_text.clear_suggestion()
    vim.g.vim_ai_autocomplete_models = nil
    vim.g.vim_ai_autocomplete_provider = nil
    vim.fn.setenv('GEMINI_API_KEY', 'test-key')
    vim.fn.setenv('ANTHROPIC_API_KEY', vim.NIL)
    original_system = vim.system
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'def sum(' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
  end)

  after_each(function()
    vim.system = original_system
    ghost_text.clear_pending()
    ghost_text.clear_suggestion()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  -- Mirror of the Vim-side field report (2026-09-10, markdown): the cursor
  -- guard alone is not enough. On an empty line -- the blank between two
  -- paragraphs -- leaving insert mode changes neither the line nor the
  -- column, so a late answer passes the guard and is drawn in NORMAL mode,
  -- where nothing ever clears it. The cursor deliberately does NOT move
  -- here: only ending the insert session may drop this answer.
  it("an answer arriving after InsertLeavePre is dropped, not drawn outside insert mode", function()
    require('vim-ai-autocomplete').setup({})
    local request = require('vim-ai-autocomplete.request')
    local finish
    vim.system = function(_, _, on_exit) finish = function() on_exit({ code = 0, stdout = body }) end end
    request.request_completion()
    vim.wait(300, function() return finish ~= nil end, 10)
    vim.api.nvim_exec_autocmds('InsertLeavePre', {})
    finish()
    vim.wait(150, function() return ghost_text.is_visible() end, 10)
    assert.is_false(ghost_text.is_visible(), 'the answer belongs to an insert session that already ended')
  end)
end)
