-- Keep both references in sync with the public interface, without starting a bridge.
local help = assert(T.read("doc/nowsync.txt"))
local too_wide = {}
for n, line in ipairs(vim.split(help, "\n")) do
  if vim.fn.strdisplaywidth(line) > 78 then table.insert(too_wide, n) end
end
T.eq("help lines wider than 78 columns", too_wide, {})

local pages, guides = {}, {}
for _, file in ipairs(vim.fn.glob("**/*.md", true, true)) do
  local path = vim.fs.normalize(file)
  -- Ignore example code and Mermaid nodes when looking for links and headings.
  pages[path] = assert(T.read(path)):gsub("```.-```", "")
  if vim.startswith(path, "docs/") then table.insert(guides, pages[path]) end
end
local docs = table.concat(guides, "\n")

-- Match the whole command, so e.g. compare!, compare-edit and compare are distinct.
local function check_command(name)
  local command = ":NowSync " .. vim.pesc(name)
  T.ok("help command " .. name, help:find("\n" .. command .. "%s"))
  T.ok("docs command " .. name, docs:find("`" .. command .. "[%s`]"))
end

local complete = require("nowsync").complete
local commands = complete("", "NowSync ")
T.ok("completion returned commands", #commands > 0)
for _, sub in ipairs(commands) do
  check_command(sub)
  -- These complete arguments (including workspace names), not actions.
  if sub ~= "compare" and sub ~= "compare!" and sub ~= "snippet" and sub ~= "logs" then
    for _, action in ipairs(complete("", "NowSync " .. sub .. " ")) do
      check_command(sub .. " " .. action)
    end
  end
end

-- Lua drops keys assigned nil. Read the declarations in M.defaults as well.
local options = {}
for key in pairs(require("nowsync.config").defaults) do options[key] = true end
local config = assert(T.read("lua/nowsync/config.lua"))
local declarations = assert(config:match("M%.defaults%s*=%s*{(.-)\n}"))
for key in declarations:gmatch("\n%s*([%w_]+)%s*=") do options[key] = true end
for key in pairs(options) do
  T.ok("help option " .. key, help:find("*nowsync-config-" .. key .. "*", 1, true))
  T.ok("docs option " .. key, docs:find("| `" .. key .. "` |", 1, true))
end

-- GitHub anchors for the ATX headings used here, including repeated headings.
local anchors = {}
for path, body in pairs(pages) do
  local ids = {}
  anchors[path] = ids
  for heading in ("\n" .. body):gmatch("\n#+ +([^\n]+)") do
    local base = vim.trim(heading):lower():gsub("[^%w_ %-]", ""):gsub(" ", "-")
    local id, i = base, 0
    while ids[id] do
      i = i + 1
      id = base .. "-" .. i
    end
    ids[id] = true
  end
end

local used = {}
for path, body in pairs(pages) do
  for image, label, url in body:gmatch("(!?)%[([^%]]*)%]%(([^%)]*)%)") do
    local name = path .. " -> " .. url
    if image == "!" then T.ok("alt text " .. name, vim.trim(label) ~= "") end
    T.ok("nonempty destination " .. name, vim.trim(url) ~= "")
    if not url:match("^%a[%w+.-]*:") and not vim.startswith(url, "//") then
      local file, fragment = url:match("^([^#]*)#?(.*)$")
      local target = file == "" and path or vim.fs.normalize(vim.fs.dirname(path) .. "/" .. file)
      T.ok("file " .. name, vim.fn.filereadable(target) == 1)
      if fragment ~= "" then T.ok("anchor " .. name, anchors[target] and anchors[target][fragment]) end
      if image == "!" then used[target] = true end
    end
  end
end

for _, file in ipairs(vim.fn.glob("docs/images/**/*", true, true)) do
  if vim.fn.filereadable(file) == 1 then
    T.ok("image used in Markdown: " .. file, used[vim.fs.normalize(file)])
  end
end

-- Never create or update tags in the checkout.
local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp)
local ok, err = pcall(function()
  for _, file in ipairs(vim.fn.glob("doc/*.txt", true, true)) do
    T.write(tmp .. "/" .. vim.fs.basename(file), assert(T.read(file)))
  end
  vim.cmd("helptags " .. vim.fn.fnameescape(tmp))
  local tags = assert(T.read(tmp .. "/tags"))
  for tag in help:gmatch("|(nowsync[%w_%-]*)|") do
    T.ok("help link " .. tag, ("\n" .. tags):find("\n" .. tag .. "\t", 1, true))
  end
end)
vim.fn.delete(tmp, "rf")
T.ok("helptags without duplicate tags: " .. tostring(err), ok)
