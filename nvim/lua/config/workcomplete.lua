-- Completion for the message boxes the pickers open in nvim:
--   slnav (Slack, cmd+s)   slnav-*.md   @ people   # channels   : emoji   / blocks   CS-… issues
--   linav (Linear, cmd+l)  linav-*.md   @ people, issues, projects      / blocks   CS-… issues
-- Everything comes from the pickers' own caches (~/.cache/{slnav,linav}/data.json), so
-- there are no API calls here. Registered as the nvim-cmp source "work" in plugins/cmp.lua.

local M = {}
local uv = vim.uv
local SLACK = vim.fn.expand(vim.env.SLNAV_CACHE or "~/.cache/slnav") .. "/data.json"
local LINEAR = vim.fn.expand("~/.cache/linav/data.json")
local STALE = 600 -- seconds; an older cache is refreshed in the background, once per nvim

-- ---------------------------------------------------------------- cache
-- A file is decoded once and again only when it changes on disk (checked at most
-- every 2s). Item lists are built once per (list, file version).

local files, built, refreshed = {}, {}, {}

local function read(path)
  local f = files[path] or {}
  files[path] = f
  if f.checked and uv.now() - f.checked < 2000 then return f.data, f.stamp end
  f.checked = uv.now()
  local st = uv.fs_stat(path)
  local stamp = st and (st.mtime.sec .. "." .. st.mtime.nsec .. ":" .. st.size) or "none"
  if stamp ~= f.stamp then
    f.stamp, f.data = stamp, nil
    local fd = st and io.open(path)
    if fd then
      local ok, data = pcall(vim.json.decode, fd:read("*a"), { luanil = { object = true, array = true } })
      fd:close()
      f.data = ok and type(data) == "table" and data or nil
    end
  end
  return f.data, f.stamp
end

local function refresh(cmd, data)
  if refreshed[cmd] or (data and os.time() - (data.fetched or 0) < STALE) then return end
  refreshed[cmd] = true
  if vim.fn.executable(cmd) == 1 then pcall(vim.fn.jobstart, { cmd, "fetch" }, { detach = true }) end
end

local function memo(name, stamp, build)
  local b = built[name]
  if not b or b.stamp ~= stamp then
    b = { stamp = stamp, items = build() }
    built[name] = b
  end
  return b.items
end

-- ---------------------------------------------------------------- items

local K = vim.lsp.protocol.CompletionItemKind

local function item(label, insert, desc, kind, sort, filter)
  return { label = label, insertText = insert, filterText = filter or label, kind = kind,
           sortText = sort .. label:lower(), labelDetails = desc and { description = desc } or nil }
end

-- The same symbol per person as in the picker (slnav mark_of: crc32 of the user id).
local SHAPES = "●◆▲■★♥♣♠⬢✚▼◉"
local function shape(uid)
  local crc = 0xFFFFFFFF
  for i = 1, #uid do
    crc = bit.bxor(crc, uid:byte(i))
    for _ = 1, 8 do
      crc = bit.bxor(bit.rshift(crc, 1), bit.band(0xEDB88320, -bit.band(crc, 1)))
    end
  end
  return vim.fn.strcharpart(SHAPES, (bit.bnot(crc) % 2 ^ 32) % 12, 1)
end

-- People who wrote in the conversation shown above the message box come first.
local function in_thread()
  local names = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].buftype == "nofile" then
      for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        local name = line:match("^%S+ (.-)  %a%a%a %d%d?:%d%d [AP]M$")
        if name then names[name] = true end
      end
    end
  end
  return names
end

local function slack_people(data)
  local here, out = in_thread(), {}
  for uid, u in pairs(data.users or {}) do
    if not u.gone and not u.ext and uid ~= data.me then
      local rank = u.bot and "3" or (here[u.name] and "0" or "2")
      out[#out + 1] = item("@" .. u.handle, "@" .. u.handle .. " ", (u.bot and "⚙" or shape(uid)) .. " " .. u.name,
        K.User, rank, "@" .. u.handle .. " " .. u.name)
    end
  end
  for _, w in ipairs({ "here", "channel", "everyone" }) do
    out[#out + 1] = item("@" .. w, "@" .. w .. " ", "notify", K.Event, "1")
  end
  return out
end

local function slack_channels(data)
  local out = {}
  for _, c in pairs(data.channels or {}) do
    if c.name and c.name ~= "" and not c.im and not c.mpim then
      out[#out + 1] = item("#" .. c.name, "#" .. c.name .. " ", c.private and "private" or nil, K.Module, "0")
    end
  end
  return out
end

local function link(text, url) return ("[%s](%s)"):format(text, url) end

-- `lead` is "@" (the Linear menu, where issues sit beside people) or "" (typed as CS-…).
local function issues(data, lead, project)
  local out = {}
  for _, i in ipairs(data.issues or {}) do
    local proj = i.project and i.project.name
    out[#out + 1] = item(lead .. i.identifier .. " " .. i.title, link(i.identifier, i.url),
      (i.state and i.state.name or "") .. (proj and " · " .. proj or ""), K.Reference,
      (project ~= "" and proj == project) and "1" or "4")
  end
  return out
end

local function linear_people(data)
  local out, seen = {}, {}
  local function add(u, full)
    if u and u.displayName and not seen[u.displayName] then
      seen[u.displayName] = true
      out[#out + 1] = item("@" .. u.displayName, "@" .. u.displayName .. " ", full, K.User, "0",
        "@" .. u.displayName .. " " .. (full or ""))
    end
  end
  for _, u in ipairs(data.users or {}) do add(u, u.name) end
  -- before the first fetch that carries the team list: whoever owns something
  for _, i in ipairs(data.issues or {}) do add(i.assignee) end
  for _, p in ipairs(data.projects or {}) do add(p.lead) end
  return out
end

local function linear_at(data, project)
  local out = linear_people(data)
  for _, p in ipairs(data.projects or {}) do
    out[#out + 1] = item("@" .. p.name, link(p.name, p.url), "project", K.Folder, p.name == project and "1" or "2")
  end
  return vim.list_extend(out, issues(data, "@", project))
end

local function snippet(name, body, desc)
  local it = item("/" .. name, body, desc, K.Snippet, "0")
  it.insertTextFormat = vim.lsp.protocol.InsertTextFormat.Snippet
  return it
end

local function slash(kind)
  local day = 86400
  local out = {
    snippet("code", "```$1\n$0\n```", "code block"),
    snippet("quote", "> $0", "quote"),
    snippet("todo", "- [ ] $0", "checklist item"),
    snippet("list", "- $1\n- $0", "bullet list"),
    snippet("steps", "1. $1\n2. $0", "numbered list"),
    snippet("link", "[$1]($0)", "link"),
    snippet("today", os.date("%Y-%m-%d"), "today's date"),
    snippet("tomorrow", os.date("%Y-%m-%d", os.time() + day), "tomorrow's date"),
    snippet("nextweek", os.date("%Y-%m-%d", os.time() + 7 * day), "a week from today"),
  }
  if kind == "slack" then
    vim.list_extend(out, {
      snippet("here", "@here $0", "notify everyone online"),
      snippet("channel", "@channel $0", "notify the whole channel"),
      snippet("shrug", "¯\\\\_(ツ)_/¯", "¯\\_(ツ)_/¯"),
      snippet("update", "*Update*\n• Done: $1\n• Next: $2\n• Blocked: $0", "status update"),
    })
  else
    vim.list_extend(out, {
      snippet("h1", "# $0", "heading 1"),
      snippet("h2", "## $0", "heading 2"),
      snippet("h3", "### $0", "heading 3"),
      snippet("table", "| $1 | $2 |\n| --- | --- |\n| $3 | $0 |", "table"),
      snippet("divider", "---\n$0", "horizontal rule"),
      snippet("bug", "## What happens\n$1\n\n## Steps to reproduce\n1. $2\n\n## Expected\n$3\n\n## Notes\n$0", "bug report"),
      snippet("spec", "## Problem\n$1\n\n## Proposal\n$2\n\n## Out of scope\n$3\n\n## Open questions\n- $0", "spec outline"),
      snippet("done", "## Done when\n- [ ] $1\n- [ ] $0", "acceptance criteria"),
    })
  end
  return out
end

local EMOJI = vim.split("+1 -1 pray tada eyes fire rocket heart white_check_mark x warning rotating_light bug "
  .. "thinking_face joy sweat_smile slightly_smiling_face smile sob cry facepalm shrug wave raised_hands clap muscle "
  .. "ok_hand point_up point_down point_right 100 bulb memo hourglass_flowing_sand calendar lock key link "
  .. "mag hammer_and_wrench wrench package truck chart_with_upwards_trend moneybag sparkles star zap boom "
  .. "question exclamation heavy_plus_sign thumbsup thumbsdown party_parrot saluting_face melting_face skull", " ")

local function emoji()
  local out = {}
  for _, e in ipairs(EMOJI) do out[#out + 1] = item(":" .. e .. ":", ":" .. e .. ": ", nil, K.Text, "0") end
  return out
end

-- ---------------------------------------------------------------- the cmp source

function M.kind(buf)
  local base = vim.fs.basename(vim.api.nvim_buf_get_name(buf or 0))
  return base:match("^slnav%-.*%.md$") and "slack" or base:match("^linav%-.*%.md$") and "linear" or nil
end

function M.items(kind, lead)
  local linear, lstamp = read(LINEAR)
  local project = vim.env.LINAV_PROJECT or ""
  refresh("linav", linear)
  if lead == "/" then return memo("slash:" .. kind, os.date("%Y-%m-%d"), function() return slash(kind) end) end
  if lead:match("%u") then
    return linear and memo("issues", lstamp .. project, function() return issues(linear, "", project) end) or {}
  end
  if kind == "linear" then
    if lead ~= "@" or not linear then return {} end
    return memo("linear@", lstamp .. project, function() return linear_at(linear, project) end)
  end
  local slack, sstamp = read(SLACK)
  refresh("slnav", slack)
  if lead == ":" then return memo("emoji", "", emoji) end
  if not slack then return {} end
  if lead == "@" then return memo("slack@", sstamp, function() return slack_people(slack) end) end
  if lead == "#" then return memo("slack#", sstamp, function() return slack_channels(slack) end) end
  return {}
end

local source = {}
function source:is_available() return M.kind() ~= nil end
function source:get_debug_name() return "work" end
function source:get_trigger_characters() return { "@", "#", "/", ":", "-" } end
function source:get_keyword_pattern()
  -- "@x", "#x", "/x", ":x" at the start of a word, or an issue key being typed (CS-12…)
  return [=[\%(\%(^\|[[:space:](]\)\zs[@#/:][^[:space:]]*\|\<\u\{2,6}-[^[:space:]]*\)]=]
end
function source:complete(params, callback)
  local lead = params.context.cursor_before_line:sub(params.offset, params.offset)
  callback({ items = M.items(M.kind(), lead), isIncomplete = false })
end
M.source = source

-- In these buffers our source comes first; words from every visible buffer (so the
-- thread above the box) and paths fill in when it has nothing.
function M.attach(buf)
  if vim.b[buf].workcomplete or not M.kind(buf) then return end
  vim.b[buf].workcomplete = true
  local cmp = require("cmp")
  local global = require("cmp.config").global.formatting.format
  local function visible()
    return vim.tbl_map(vim.api.nvim_win_get_buf, vim.api.nvim_tabpage_list_wins(0))
  end
  vim.api.nvim_buf_call(buf, function()
    cmp.setup.buffer({
      sources = cmp.config.sources({ { name = "work" } }, {
        { name = "buffer", option = { get_bufnrs = visible } },
        { name = "path" },
      }),
      -- match quality first, then our own ranking (in the thread, in this project)
      sorting = { comparators = { cmp.config.compare.offset, cmp.config.compare.exact, cmp.config.compare.score,
                                  cmp.config.compare.sort_text } },
      formatting = {
        format = function(entry, it)
          if entry.source.name ~= "work" then return global and global(entry, it) or it end
          local ci = entry:get_completion_item()
          if vim.fn.strdisplaywidth(it.abbr) > 60 then it.abbr = vim.fn.strcharpart(it.abbr, 0, 59) .. "…" end
          it.kind, it.menu = "", ci.labelDetails and ci.labelDetails.description or ""
          return it
        end,
      },
    })
  end)
  -- cmp misses a trigger typed as the very first key after entering insert mode
  -- (a message that opens with @name), so ask for the menu ourselves then.
  vim.api.nvim_create_autocmd("TextChangedI", {
    buffer = buf,
    callback = function()
      local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
      if not before:match("^[@#/:]$") and not before:match("[%s(][@#/:]$") then return end
      vim.schedule(function()
        if vim.api.nvim_get_mode().mode == "i" and not cmp.visible() then cmp.complete() end
      end)
    end,
  })
end

vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufWinEnter" }, {
  group = vim.api.nvim_create_augroup("workcomplete", { clear = true }),
  pattern = { "*/slnav-*.md", "*/linav-*.md" },
  callback = function(ev) M.attach(ev.buf) end,
})

return M
