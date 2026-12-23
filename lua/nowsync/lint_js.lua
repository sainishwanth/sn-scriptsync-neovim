-- Both readers emit whole literals and byte positions. Never scan their contents for calls.
local M = {}

local function tree(source, emit)
  local parser = vim.treesitter.get_string_parser(source, "javascript")
  local root = parser:parse()[1]:root()
  if root:has_error() then return false end
  local function visit(node)
    local kind = node:type()
    if kind == "comment" or kind == "string" or kind == "template_string" or kind == "regex"
      or node:child_count() == 0 then
      local _, _, start = node:start()
      local _, _, finish = node:end_()
      emit(start + 1, finish)
    else
      for child in node:iter_children() do visit(child) end
    end
  end
  visit(root)
  return true
end

local scan

local function literal(s, i, quote, depth)
  local class = false
  local j = i + 1
  while j <= #s do
    local c = s:sub(j, j)
    if c == "\\" then
      j = j + 1
    elseif c == "\n" and quote ~= "`" then
      return
    elseif quote == "/" and c == "[" then
      class = true
    elseif quote == "/" and c == "]" then
      class = false
    elseif c == quote and not class then
      if quote == "/" then return s:match("^%a*()", j + 1) - 1 end
      return j
    elseif quote == "`" and s:sub(j, j + 1) == "${" then
      if depth > 32 then return end
      j = scan(s, nil, j + 2, depth + 1)
      if not j then return end
    end
    j = j + 1
  end
end

local before_regex = {}
for word in ("return throw case yield typeof void delete in of instanceof await else do new default"):gmatch("%w+") do
  before_regex[word] = true
end

-- With no emitter, find the closing brace of a template substitution.
scan = function(s, emit, i, depth)
  local prev, braces = "", 0
  while i <= #s do
    local c, pair = s:sub(i, i), s:sub(i, i + 1)
    local last
    if c:match("%s") then
      last = s:match("^%s+()", i) - 1
    elseif pair == "//" then
      last = (s:find("\n", i, true) or #s + 1) - 1
    elseif pair == "/*" then
      last = select(2, s:find("*/", i + 2, true))
    elseif c == "/" and prev:match("^[%w_$]+$") and not before_regex[prev] then
      last = i -- division
    elseif c == "'" or c == '"' or c == "`" or c == "/" then
      last = literal(s, i, c, depth)
    elseif pair == "=>" then
      last = i + 1
    else
      last = (s:match("^[%w_$\128-\255]+()", i) or i + 1) - 1
    end
    if not last then return false end
    if not c:match("%s") then
      if emit then
        emit(i, last)
      elseif c == "{" then
        braces = braces + 1
      elseif c == "}" then
        if braces == 0 then return i end
        braces = braces - 1
      end
      if pair ~= "//" and pair ~= "/*" then prev = s:sub(i, last) end
    end
    i = last + 1
  end
  return emit ~= nil
end

local close = { ["("] = ")", ["["] = "]", ["{"] = "}" }

function M.tokens(source)
  local words, positions, ends, ignore, stack = {}, {}, {}, {}, {}
  local invalid = false
  local row, start, newline = 0, 1, source:find("\n", 1, true)
  local function emit(first, last)
    while newline and newline < first do
      row, start = row + 1, newline + 1
      newline = source:find("\n", start, true)
    end
    local word = source:sub(first, last)
    if word:sub(1, 2) == "//" then
      local directive = vim.trim(word:sub(3))
      ignore[row] = directive == "nowsync-ignore" or directive:match("^nowsync%-ignore%s+(%S+)$")
    elseif word:sub(1, 2) ~= "/*" then
      local i = #words + 1
      words[i], positions[i] = word, { row, first - start }
      if close[word] then
        stack[#stack + 1] = i
      elseif word == ")" or word == "]" or word == "}" then
        local open = table.remove(stack)
        if open and close[words[open]] == word then ends[open] = i else invalid = true end
      end
    end
  end
  local ok, complete = pcall(tree, source, emit)
  if not ok and #words == 0 then complete = scan(source, emit, 1, 0) end
  if complete ~= true or invalid or #stack > 0 then return {} end
  return words, positions, ends, ignore
end

return M
