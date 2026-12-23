-- Small XML reader for update set payloads. Not a validator: it handles elements, attributes, text,
-- CDATA, comments, processing instructions and entities, and refuses document type declarations.
local M = {}

local NAMED = { lt = "<", gt = ">", amp = "&", quot = '"', apos = "'" }

local function utf8(code)
  if code < 0x80 then return string.char(code) end
  if code < 0x800 then return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40) end
  if code < 0x10000 then
    return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
  end
  return string.char(0xF0 + math.floor(code / 0x40000), 0x80 + math.floor(code / 0x1000) % 0x40,
    0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
end

local function decode(s)
  return (s:gsub("&(#?[%w]+);", function(e)
    local code = e:match("^#x(%x+)$")
    code = code and tonumber(code, 16) or tonumber(e:match("^#(%d+)$"))
    if code and code <= 0x10FFFF then return utf8(code) end
    return NAMED[e] or ("&" .. e .. ";")
  end))
end

--- End of a tag that starts at `i`, ignoring '>' inside attribute values.
local function tag_end(s, i)
  local quote
  for p = i, #s do
    local c = s:sub(p, p)
    if quote then
      if c == quote then quote = nil end
    elseif c == '"' or c == "'" then
      quote = c
    elseif c == ">" then
      return p
    end
  end
end

--- @return table|nil root { name, attrs, children, text }, string|nil error
function M.parse(s)
  local top = { name = "", children = {}, parts = {} }
  local stack = { top }
  local i = 1
  while i <= #s do
    local lt = s:find("<", i, true)
    local node = stack[#stack]
    if not lt then lt = #s + 1 end
    if lt > i then table.insert(node.parts, decode(s:sub(i, lt - 1))) end
    if lt > #s then break end
    if s:sub(lt, lt + 8) == "<![CDATA[" then
      local close = s:find("]]>", lt + 9, true)
      if not close then return nil, "unterminated CDATA" end
      table.insert(node.parts, s:sub(lt + 9, close - 1))
      i = close + 3
    elseif s:sub(lt, lt + 3) == "<!--" then
      local close = s:find("-->", lt + 4, true)
      if not close then return nil, "unterminated comment" end
      i = close + 3
    elseif s:sub(lt, lt + 1) == "<?" then
      local close = s:find("?>", lt + 2, true)
      if not close then return nil, "unterminated instruction" end
      i = close + 2
    elseif s:sub(lt, lt + 1) == "<!" then
      return nil, "document type declarations are not supported"
    else
      local gt = tag_end(s, lt + 1)
      if not gt then return nil, "unterminated tag" end
      local body = s:sub(lt + 1, gt - 1)
      i = gt + 1
      if body:sub(1, 1) == "/" then
        local name = vim.trim(body:sub(2))
        if #stack == 1 or node.name ~= name then return nil, "unexpected </" .. name .. ">" end
        node.text = table.concat(node.parts)
        node.parts = nil
        table.remove(stack)
      else
        local empty = body:sub(-1) == "/"
        if empty then body = body:sub(1, -2) end
        local name = body:match("^[^%s]+")
        if not name then return nil, "tag without a name" end
        local el = { name = name, attrs = {}, children = {}, parts = {} }
        for k, _, v in body:sub(#name + 1):gmatch("([%w_:%.%-]+)%s*=%s*([\"'])(.-)%2") do el.attrs[k] = decode(v) end
        table.insert(node.children, el)
        if empty then
          el.text, el.parts = "", nil
        else
          table.insert(stack, el)
        end
      end
    end
  end
  if #stack > 1 then return nil, "<" .. stack[#stack].name .. "> is not closed" end
  if #top.children ~= 1 then return nil, "no single root element" end
  return top.children[1]
end

local function child(el, name)
  for _, c in ipairs(el.children) do
    if c.name == name then return c end
  end
end

--- Fields of one record in an update payload. sys_id is checked when given.
--- @return table|nil field -> text (false for fields with nested elements), string|nil error
function M.record_fields(payload, tbl, sys_id)
  local root, err = M.parse(payload)
  if not root then return nil, err end
  local rec
  local function search(el)
    for _, c in ipairs(el.children) do
      if rec then return end
      local id = c.name == tbl and child(c, "sys_id")
      if id and (not sys_id or id.text == sys_id) then rec = c end
      if c.name == "record_update" or c.name == "unload" then search(c) end
    end
  end
  search({ children = { root } })
  if not rec then return nil, "the payload does not contain this record" end
  if (rec.attrs.action or ""):upper() == "DELETE" then return nil, "the record was deleted in this version" end
  local out = {}
  for _, c in ipairs(rec.children) do out[c.name] = #c.children == 0 and c.text or false end
  return out
end

return M
