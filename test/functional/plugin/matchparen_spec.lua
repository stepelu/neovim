local t = require('test.testutil')
local n = require('test.functional.testnvim')()
local Screen = require('test.functional.ui.screen')

local describe, it, before_each = t.describe, t.it, t.before_each
local clear = n.clear
local command = n.command
local api = n.api
local feed = n.feed
local eq = t.eq

describe('matchparen', function()
  local screen --- @type test.functional.ui.screen

  before_each(function()
    clear { args = { '-u', 'NORC' } }
    screen = Screen.new(20, 5)
    screen:set_default_attr_ids({
      [0] = { bold = true, foreground = 255 },
      [1] = { bold = true },
    })
  end)

  it('uses correct column after i_<Up>. Vim patch 7.4.1296', function()
    command('set noautoindent nosmartindent nocindent laststatus=0')
    eq(1, api.nvim_get_var('loaded_matchparen'))
    feed('ivoid f_test()<cr>')
    feed('{<cr>')
    feed('}')

    -- critical part: up + cr should result in an empty line in between the
    -- brackets... if the bug is there, the empty line will be before the '{'
    feed('<up>')
    feed('<cr>')

    screen:expect([[
      void f_test()       |
      {                   |
      ^                    |
      }                   |
      {1:-- INSERT --}        |
    ]])
  end)

  it(':NoMatchParen, :DoMatchParen', function()
    api.nvim_buf_set_lines(0, 0, -1, false, { '(a)' })
    command('split')
    local function count()
      n.poke_eventloop()
      return vim.tbl_map(function(win)
        return #n.fn.getmatches(win)
      end, api.nvim_list_wins())
    end
    feed('l$')
    eq({ 1, 0 }, count())
    command('NoMatchParen')
    eq({ 0, 0 }, count())
    feed('0')
    eq({ 0, 0 }, count())
    command('DoMatchParen')
    eq({ 1, 1 }, count())
    feed('l')
    eq({ 0, 1 }, count())
    feed('l')
    eq({ 1, 1 }, count())
  end)

  it('matches treesitter pairs in another window', function()
    api.nvim_buf_set_lines(0, 0, -1, false, { 'print(")(abc)")', '-- (comment)' })
    n.exec_lua(function()
      vim.treesitter.start(0, 'lua')
    end)
    local win = api.nvim_get_current_win()
    command('new')
    for _, case in ipairs({
      { { 1, 5 }, { { 1, 6, 1 }, { 1, 15, 1 } } },
      { { 1, 8 }, { { 1, 9, 1 }, { 1, 13, 1 } } },
      { { 1, 12 }, { { 1, 13, 1 }, { 1, 9, 1 } } },
      { { 2, 3 }, { { 2, 4, 1 }, { 2, 12, 1 } } },
      { { 2, 11 }, { { 2, 12, 1 }, { 2, 4, 1 } } },
    }) do
      api.nvim_win_set_cursor(win, case[1])
      eq(
        case[2],
        n.exec_lua(function(target_win)
          require('nvim.matchparen').highlight_matching_pair(target_win)
          local match = vim.fn.getmatches(target_win)[1]
          return { match.pos1, match.pos2 }
        end, win)
      )
    end
  end)

  it('does not redraw the whole window when matching at the cursor', function()
    screen:try_resize(20, 10)
    command('set laststatus=0 scrolloff=0')
    api.nvim_buf_set_lines(0, 0, -1, false, n.fn['repeat']({ '(abc)' }, 12))
    n.exec_lua(function()
      _G.redrawn = {}
      vim.api.nvim_set_decoration_provider(vim.api.nvim_create_namespace('test'), {
        on_range = function(_, _, _, row, _, end_row, end_col)
          for r = row, end_col > 0 and end_row or end_row - 1 do
            _G.redrawn[r] = true
          end
        end,
      })
    end)
    command('redraw!')
    n.exec_lua('_G.redrawn = {}')
    feed('<C-E>')
    eq({ 2, 0 }, api.nvim_win_get_cursor(0))
    eq('MatchParen', n.fn.getmatches()[1].group)
    eq(true, n.exec_lua('return _G.redrawn[9]'))
    eq(vim.NIL, n.exec_lua('return _G.redrawn[3]'))

    feed('10G')
    n.exec_lua('_G.redrawn = {}')
    feed('<C-Y>')
    eq(1, n.fn.line('w0'))
    eq('MatchParen', n.fn.getmatches()[1].group)
    eq(true, n.exec_lua('return _G.redrawn[0]'))
    eq(vim.NIL, n.exec_lua('return _G.redrawn[3]'))
  end)

  it('keeps rows aligned when a newly visible line wraps', function()
    screen:try_resize(20, 10)
    command('set laststatus=0 scrolloff=0')
    n.fn.setline(1, n.fn.range(1, 12))
    n.fn.setline(2, '(x)')
    n.exec_lua(function()
      local a = vim.api
      local ns = a.nvim_create_namespace('wrap')
      local text = { virt_text = { { ('x'):rep(25) } }, virt_text_pos = 'inline' }
      -- Enable inline text in this buffer outside the viewport.
      a.nvim_buf_set_extmark(0, ns, 11, 0, text)
      text.ephemeral = true
      a.nvim_set_decoration_provider(ns, {
        on_range = function(_, _, buf, row)
          if row == 0 then
            a.nvim_buf_set_extmark(buf, ns, row, 0, text)
          end
        end,
      })
    end)
    feed('2Gzt')
    command('redraw!')
    feed('<C-Y>')
    eq('4', n.fn.screenstring(5, 1))
  end)

  it('preserves the target of L after scrolling over a wrapped match', function()
    screen:try_resize(20, 10)
    command('set laststatus=0 scrolloff=0 smoothscroll startofline')
    n.fn.setline(1, n.fn.range(1, 30))
    n.fn.setline(5, { '(' .. ('x'):rep(25) .. ')', '(' .. ('a'):rep(125) .. ')' })
    feed('6G$<C-U>$Lx')
    eq(6, n.fn.line('.'))
    eq(('a'):rep(125) .. ')', n.fn.getline(6))
  end)

  it('uses the treesitter tree', function()
    -- The bracket in the macro is not in a string or comment.
    api.nvim_buf_set_lines(0, 0, -1, false, { 'void f(void) {', '#define X {', '}' })
    n.exec_lua(function()
      vim.treesitter.start(0, 'c')
      vim.treesitter.get_parser():parse(true)
    end)
    --- @return integer[][]
    local function highlighted(row, col)
      api.nvim_win_set_cursor(0, { row, col })
      return n.exec_lua(function()
        require('nvim.matchparen').highlight_matching_pair()
        local match = vim.fn.getmatches()[1] or {}
        return { match.pos1, match.pos2 }
      end)
    end
    eq({ { 1, 14, 1 }, { 3, 1, 1 } }, highlighted(1, 13))
    eq({ { 3, 1, 1 }, { 1, 14, 1 } }, highlighted(3, 0))
    -- Only 'matchpairs' are highlighted.
    command('set matchpairs=(:)')
    eq({}, highlighted(1, 13))
  end)
end)
