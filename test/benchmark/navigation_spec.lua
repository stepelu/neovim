-- Run with: make benchmark TEST_FILE=test/benchmark/navigation_spec.lua
local n = require('test.functional.testnvim')()
local t = require('test.testutil')

t.describe('scrolling wrapped lines', function()
  for _, case in ipairs({
    { 'keyboard', '<C-Y>', '<C-E>' },
    { 'wheel', '<ScrollWheelUp><50,20>', '<ScrollWheelDown><50,20>' },
  }) do
    local name, up, down = unpack(case)
    t.it(name, function()
      n.clear({ args_rm = { '--cmd' } })
      n.api.nvim_ui_attach(100, 50, { rgb = true, ext_linegrid = true })
      n.command('set mouse=a mousescroll=ver:1 scrolloff=0 wrap smoothscroll cursorline noshowcmd')
      n.command('set noswapfile conceallevel=2 concealcursor=n')
      n.command('syntax match Term /alpha/ conceal cchar=α')
      n.fn.setline(1, n.fn['repeat']({ ('word alpha '):rep(16) }, 400))
      -- Scroll up 60 rows and down 120. A query waits for the input to finish.
      local input = up:rep(60) .. down:rep(120)
      t.bench(function()
        n.command('normal! 201G0zt')
        n.command('redraw!')
        n.feed(input)
        t.eq(231, n.fn.line('w0'))
      end, { n = 5, warmup = 1, label = name })
    end)
  end
end)
