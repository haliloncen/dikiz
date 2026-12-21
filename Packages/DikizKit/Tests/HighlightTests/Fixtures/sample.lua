-- Synthetic Lua.
local M = {}

function M.fib(n)
  if n < 2 then return n end
  return M.fib(n - 1) + M.fib(n - 2)
end

print(string.format("%d", M.fib(10)))
return M
