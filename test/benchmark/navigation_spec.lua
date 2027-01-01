-- Run with: make benchmark TEST_FILE=test/benchmark/navigation_spec.lua
local n = require('test.functional.testnvim')()
local t = require('test.testutil')

-- Time completed frames as seen by a linegrid client. Avoid polling Nvim
-- during a run, since that can interrupt normal processing and force a flush.
local function measure(input)
  local session = n.get_session()
  n.command('normal! 201G0zt')
  n.command('redraw!')
  while session:next_message(0) do
  end

  local start = vim.uv.hrtime()
  session:notify('nvim_input', input)
  local first, last, gap = nil, start, 0
  local top, shown, delta = 200, 200, 0
  repeat
    local msg = assert(session:next_message(10000), 'scroll did not finish')
    if msg[2] == 'redraw' then
      for _, event in ipairs(msg[3]) do
        if event[1] == 'win_viewport' then
          -- Scrolling within a wrapped line can leave the topline unchanged.
          for i = 2, #event do
            top = event[i][3]
            delta = delta + event[i][8]
          end
        elseif event[1] == 'flush' then
          if top ~= shown or delta ~= 0 then
            local now = vim.uv.hrtime()
            first = first or now
            gap = math.max(gap, now - last)
            last = now
          end
          shown, delta = top, 0
        end
      end
    end
  until shown == 230
  return first - start, gap, last - start
end

t.describe('queued scrolling', function()
  for _, case in ipairs({
    { 'keyboard', '<C-Y>', '<C-E>' },
    { 'keyboard with 200 µs WinScrolled callback', '<C-Y>', '<C-E>', true },
    { 'wheel', '<ScrollWheelUp><50,20>', '<ScrollWheelDown><50,20>' },
  }) do
    local name, up, down, slow = unpack(case)
    t.it(name, function()
      n.clear({ args_rm = { '--cmd' } })
      n.api.nvim_ui_attach(100, 50, { rgb = true, ext_linegrid = true })
      n.command('set mouse=a mousescroll=ver:1 scrolloff=0 wrap smoothscroll cursorline noshowcmd')
      n.command('set conceallevel=2 concealcursor=n')
      n.command('syntax match Term /alpha/ conceal cchar=α')
      -- Two rows per line. Going up 60 rows then down 120 reaches the
      -- target topline only on the last input.
      n.fn.setline(1, n.fn['repeat']({ ('word alpha '):rep(16) }, 400))
      if slow then
        n.exec_lua(function()
          vim.api.nvim_create_autocmd('WinScrolled', {
            callback = function()
              local deadline = vim.uv.hrtime() + 200000
              while vim.uv.hrtime() < deadline do
              end
            end,
          })
        end)
      end
      local input = up:rep(60) .. down:rep(120)
      local first, gaps, total = {}, {}, {}
      measure(input) -- Warm up.
      for i = 1, 5 do
        first[i], gaps[i], total[i] = measure(input)
      end
      t.bench_report(first, { label = 'First viewport change' })
      t.bench_report(gaps, { label = 'Longest frame gap' })
      t.bench_report(total, { label = 'Time to final position' })
    end)
  end
end)
