-- Normal mode tests.

local t = require('test.testutil')
local n = require('test.functional.testnvim')()
local Screen = require('test.functional.ui.screen')

local describe, it, before_each = t.describe, t.it, t.before_each
local clear = n.clear
local feed = n.feed
local fn = n.fn
local command = n.command
local eq = t.eq
local api = n.api

describe('Normal mode', function()
  before_each(clear)

  it('setting &winhighlight or &winblend does not change curswant #27470', function()
    fn.setline(1, { 'long long lone line', 'short line' })
    feed('ggfi')
    local pos = fn.getcurpos()
    feed('j')
    command('setlocal winblend=10 winhighlight=Visual:Search')
    feed('k')
    eq(pos, fn.getcurpos())
  end)

  it('&showcmd does not crash with :startinsert #28419', function()
    local screen = Screen.new(60, 17)
    fn.jobstart({ n.nvim_prog, '--clean', '--cmd', 'startinsert' }, {
      term = true,
      env = { VIMRUNTIME = os.getenv('VIMRUNTIME') },
    })
    screen:expect({
      grid = [[
        ^                                                            |
        ~                                                           |*13
        [No Name]                                 0,1            All|
        -- INSERT --                                                |
                                                                    |
      ]],
      attr_ids = {},
    })
  end)

  it('replacing with ZWJ emoji sequences', function()
    local screen = Screen.new(30, 8)
    api.nvim_buf_set_lines(0, 0, -1, true, { 'abcdefg' })
    feed('05r🧑‍🌾') -- ZWJ
    screen:expect([[
      🧑‍🌾🧑‍🌾🧑‍🌾🧑‍🌾^🧑‍🌾fg                  |
      {1:~                             }|*6
                                    |
    ]])

    feed('2r🏳️‍⚧️') -- ZWJ and variant selectors
    screen:expect([[
      🧑‍🌾🧑‍🌾🧑‍🌾🧑‍🌾🏳️‍⚧️^🏳️‍⚧️g                 |
      {1:~                             }|*6
                                    |
    ]])
  end)

  it('"gk" does not crash with signcolumn=yes in narrow window #31274', function()
    feed('o<Esc>')
    command('1vsplit | setlocal signcolumn=yes')
    feed('gk')
    n.assert_alive()
  end)

  it("'] after a forced blockwise exclusive motion", function()
    n.exec([=[
      function! Opfunc(type)
        let g:marks = [getpos("'[")[1:3], getpos("']")[1:3]]
      endfunction
      set operatorfunc=Opfunc
    ]=])
    fn.setline(1, { 'abcd' })
    feed('02|g@<C-v>l')
    eq({ { 1, 2, 0 }, { 1, 3, 0 } }, api.nvim_get_var('marks'))
    fn.setline(1, { 'ab cd' })
    feed('0y<C-v>w')
    eq({ 'ab c' }, fn.getreg('"', 1, 1))
    eq({ 0, 1, 4, 0 }, fn.getpos("']"))
    -- With 'selection' exclusive the block is only "b".
    command('set selection=exclusive')
    fn.setline(1, { 'abcd' })
    feed('02|y<C-v>l')
    eq({ 'b' }, fn.getreg('"', 1, 1))
    eq({ 0, 1, 2, 0 }, fn.getpos("']"))
  end)

  local function check_motion(screen, keys, autocmd)
    fn.setline(1, fn.range(1, 10))
    screen:expect({ any = '%^1 +' })
    local start = screen._cursor.row
    command('autocmd CursorMoved * ' .. autocmd)
    feed(keys)
    local seen = false
    screen:expect(function()
      local row = screen._cursor.row
      seen = seen or (start < row and row < start + 3)
      eq(start + 3, row)
    end)
    eq(true, seen)
  end

  it('shows a completed motion if a callback fills the frame budget', function()
    local screen = Screen.new(40, 10)
    -- Even if a callback flushes early, the updated cursor must reach the UI.
    local callback = '++once lua vim.uv.sleep(20); vim.api.nvim__redraw({ flush = true })'
    check_motion(screen, 'jjj', callback)
  end)

  it('shows a Visual motion in a floating window', function()
    local screen = Screen.new(40, 10)
    api.nvim_open_win(0, true, { relative = 'editor', row = 1, col = 3, width = 12, height = 6 })
    -- Two moves together fill the budget, even if neither does by itself.
    check_motion(screen, 'vjjj', 'lua vim.uv.sleep(5)')
  end)

  it('does not flush between a late layout change and its redraw', function()
    local screen = Screen.new(30, 8)
    command('set scrolloff=0')
    fn.setline(1, fn.range(1, 20))
    screen:expect({ any = '%^1 +' })
    n.exec_lua(function()
      local ns = vim.api.nvim_create_namespace('test')
      vim.api.nvim_set_decoration_provider(ns, {
        on_end = function()
          if vim.fn.line('.') == 2 then
            vim.uv.sleep(20)
            vim.api.nvim_buf_set_extmark(0, ns, 1, 0, {
              virt_text = { { 'added' } },
              virt_text_pos = 'inline',
            })
          end
        end,
      })
    end)
    feed('<C-E><C-E>')
    local stale = false
    screen:expect(function()
      local grid = screen:get_snapshot().grid
      -- Never show the cursor past the inline text while it is still missing.
      stale = stale or grid:find('2 +%^') ~= nil
      eq(true, grid:find('%^3 +') ~= nil)
    end)
    eq(false, stale)
  end)

  it('does not queue a UI refresh ahead of a sign from the next mapping', function()
    local screen = Screen.new(40, 12)
    command('set laststatus=2 relativenumber scrolloff=0')
    fn.setline(1, fn.range(1, 12))
    fn.setline(4, ('a'):rep(35))
    screen:expect({ any = '%^1 +' })
    n.exec_lua(function()
      local ns = vim.api.nvim_create_namespace('')
      local attached = false
      vim.api.nvim_set_decoration_provider(ns, {
        on_win = function()
          if not attached and vim.fn.line('.') == 2 then
            attached = true
            vim.ui_attach(ns, { ext_popupmenu = true }, function() end)
            vim.uv.sleep(20)
          end
        end,
      })
      vim.keymap.set('n', 'Q', function()
        vim.schedule(function()
          vim.api.nvim_buf_set_extmark(0, ns, 3, 0, { sign_text = 'A' })
        end)
        vim.wait(0) -- Process the scheduled sign and any queued UI refresh.
        vim.cmd('normal! Lx')
      end)
    end)
    feed('jQ')
    -- The sign makes line 4 wrap, so the last visible line is 9.
    t.retry(nil, nil, function()
      eq({ '', '10' }, fn.getline(9, 10))
    end)
  end)

  it('does not place a new float under a queued click', function()
    local screen = Screen.new(40, 10)
    fn.setline(1, fn.range(1, 80))
    screen:expect({ any = '%^1 +' })
    n.exec_lua(function()
      vim.api.nvim_create_autocmd('CursorMoved', {
        once = true,
        callback = function()
          vim.api.nvim_open_win(0, false, {
            relative = 'editor',
            row = 2,
            col = 3,
            width = 12,
            height = 2,
          })
          vim.uv.sleep(20)
        end,
      })
    end)
    feed('j<LeftMouse><4,2>x')
    eq('', fn.getline(3))
  end)

  it('does not raise a float under a queued click', function()
    local screen = Screen.new(40, 10)
    local upper = n.exec_lua(function()
      local opts = { relative = 'editor', row = 2, col = 3, width = 12, height = 2 }
      local win = vim.api.nvim_open_win(0, false, opts)
      vim.api.nvim_open_win(0, false, opts)
      return win
    end)
    fn.setline(1, 'AAAAA')
    screen:expect({ any = 'AAAAA' })
    command('autocmd CursorMoved * lua vim.uv.sleep(20)')
    feed('<C-w>w<C-w>p<LeftMouse><4,2>')
    eq(upper, api.nvim_get_current_win())
  end)

  it('keeps recorded macros and lazy mappings from flushing between motions', function()
    local screen = Screen.new(40, 10)
    fn.setline(1, fn.range(1, 10))
    screen:expect({ any = '%^1 +' })
    command('autocmd CursorMoved * lua vim.uv.sleep(15)')

    local function check(keys, from, to)
      local intermediate = false
      feed(keys)
      screen:expect(function()
        local row = screen._cursor.row
        intermediate = intermediate or (row ~= from and row ~= to)
        eq(to, row)
      end)
      eq(false, intermediate)
    end

    fn.setreg('q', 'jjj')
    check('@q', 1, 4)
    command('set lazyredraw | nnoremap Q kkk')
    check('Q', 4, 1)
  end)
end)
