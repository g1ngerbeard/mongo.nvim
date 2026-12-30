-- MongoDB playground runner: executes *.mongodb.js buffers/selections via mongosh,
-- formats output as pretty JSON, and provides the :MongoCollections picker.
local M = {}

local mongo = require("mongo")
local result_buf

local function detect_active_db(bufnr, row)
  local ok, completion = pcall(require, "mongo.completion")
  if ok and completion.detect_buffer_db then
    return completion.detect_buffer_db(bufnr, row)
  end
  return nil
end

local function pretty_json(text)
  if text == "" or not pcall(vim.json.decode, text) then
    return nil
  end
  local out = {}
  local indent = 0
  local i = 1
  local n = #text

  local function next_non_ws(pos)
    while pos <= n do
      local c = text:sub(pos, pos)
      if c ~= " " and c ~= "\t" and c ~= "\n" and c ~= "\r" then
        return c, pos
      end
      pos = pos + 1
    end
    return nil, pos
  end

  while i <= n do
    local ch = text:sub(i, i)
    if ch == '"' then
      local j = i + 1
      while j <= n do
        local c = text:sub(j, j)
        if c == "\\" then
          j = j + 2
        elseif c == '"' then
          break
        else
          j = j + 1
        end
      end
      table.insert(out, text:sub(i, j))
      i = j + 1
    elseif ch == "{" or ch == "[" then
      local close = ch == "{" and "}" or "]"
      local nxt, nxt_pos = next_non_ws(i + 1)
      if nxt == close then
        table.insert(out, ch .. close)
        i = nxt_pos + 1
      else
        indent = indent + 1
        table.insert(out, ch .. "\n" .. string.rep("  ", indent))
        i = i + 1
      end
    elseif ch == "}" or ch == "]" then
      indent = indent - 1
      table.insert(out, "\n" .. string.rep("  ", indent) .. ch)
      i = i + 1
    elseif ch == "," then
      table.insert(out, ",\n" .. string.rep("  ", indent))
      i = i + 1
    elseif ch == ":" then
      table.insert(out, ": ")
      i = i + 1
    elseif ch == " " or ch == "\t" or ch == "\n" or ch == "\r" then
      i = i + 1
    else
      local _, j = text:find('[^%s"{}%[%],:]+', i)
      j = j or i
      table.insert(out, text:sub(i, j))
      i = j + 1
    end
  end

  return table.concat(out)
end

local function show(lines, env, ft)
  if not (result_buf and vim.api.nvim_buf_is_valid(result_buf)) then
    result_buf = vim.api.nvim_create_buf(false, true)
  end
  vim.bo[result_buf].filetype = ft or "javascript"
  vim.api.nvim_buf_set_lines(result_buf, 0, -1, false, lines)
  if vim.fn.bufwinid(result_buf) == -1 then
    local split = mongo.config.result_split or "botright"
    vim.cmd(split .. " sbuffer " .. result_buf)
    vim.cmd("wincmd p")
  end
  vim.wo[vim.fn.bufwinid(result_buf)].winbar = " mongo: " .. env
end

local function resolve_uri_for_run(uri, env, refresh, on_done)
  mongo.resolve_uri(uri, env, {
    refresh = refresh,
    on_status = function(msg)
      show({ msg }, env)
    end,
    on_error = function(err)
      local lines = vim.split(err, "\n")
      table.insert(lines, 1, "// 1Password error:")
      show(lines, env)
      vim.notify("Mongo: " .. err, vim.log.levels.ERROR)
    end,
  }, on_done)
end

local NON_EXPR_KEYWORDS = {
  ["const"] = true,
  ["let"] = true,
  ["var"] = true,
  ["function"] = true,
  ["class"] = true,
  ["if"] = true,
  ["for"] = true,
  ["while"] = true,
  ["do"] = true,
  ["switch"] = true,
  ["try"] = true,
  ["throw"] = true,
  ["return"] = true,
  ["break"] = true,
  ["continue"] = true,
  ["import"] = true,
  ["export"] = true,
  ["use"] = true,
  ["show"] = true,
  ["cls"] = true,
  ["exit"] = true,
  ["quit"] = true,
}

local CONT_START = {
  ["."] = true,
  ["["] = true,
  ["("] = true,
  ["?"] = true,
  [":"] = true,
  ["+"] = true,
  ["-"] = true,
  ["*"] = true,
  ["/"] = true,
  ["%"] = true,
  ["="] = true,
  ["&"] = true,
  ["|"] = true,
  [","] = true,
}

local CONT_END = {
  ["."] = true,
  [","] = true,
  ["+"] = true,
  ["-"] = true,
  ["*"] = true,
  ["/"] = true,
  ["%"] = true,
  ["="] = true,
  ["?"] = true,
  [":"] = true,
  ["&"] = true,
  ["|"] = true,
  ["!"] = true,
  ["<"] = true,
  [">"] = true,
  ["~"] = true,
  ["^"] = true,
}

local REGEX_PREV = {
  [""] = true,
  ["("] = true,
  ["["] = true,
  ["{"] = true,
  [","] = true,
  [";"] = true,
  [":"] = true,
  ["="] = true,
  ["!"] = true,
  ["&"] = true,
  ["|"] = true,
  ["?"] = true,
  ["+"] = true,
  ["-"] = true,
  ["*"] = true,
  ["%"] = true,
  ["<"] = true,
  [">"] = true,
  ["~"] = true,
  ["^"] = true,
  ["\n"] = true,
}

local function split_last_statement(code)
  local n = #code
  local i = 1
  local depth = 0
  local has_token = false
  local stmt_start = 1
  local last_code_pos = 0
  local prev_ch = ""
  local last_start, last_end

  local function skip_ws_and_comments(pos)
    while pos <= n do
      local c = code:sub(pos, pos)
      if c == " " or c == "\t" or c == "\r" or c == "\n" then
        pos = pos + 1
      elseif c == "/" and code:sub(pos + 1, pos + 1) == "/" then
        local nl = code:find("\n", pos + 2, true)
        pos = nl and (nl + 1) or (n + 1)
      elseif c == "/" and code:sub(pos + 1, pos + 1) == "*" then
        local ce = code:find("*/", pos + 2, true)
        pos = ce and (ce + 2) or (n + 1)
      else
        break
      end
    end
    return pos
  end

  while i <= n do
    local ch = code:sub(i, i)
    local nxt = code:sub(i + 1, i + 1)

    if ch == " " or ch == "\t" or ch == "\r" then
      i = i + 1
    elseif ch == "/" and nxt == "/" then
      local nl = code:find("\n", i + 2, true)
      i = nl or (n + 1)
    elseif ch == "/" and nxt == "*" then
      local ce = code:find("*/", i + 2, true)
      i = ce and (ce + 2) or (n + 1)
    elseif ch == "\n" then
      if depth == 0 and has_token then
        local next_pos = skip_ws_and_comments(i + 1)
        if next_pos <= n then
          local nc = code:sub(next_pos, next_pos)
          local ws, we = code:find("[%a_][%w_]*", next_pos)
          local nw = ws == next_pos and code:sub(ws, we) or nil
          local cont = CONT_END[prev_ch]
            or CONT_START[nc]
            or nw == "else"
            or nw == "catch"
            or nw == "finally"
          if not cont then
            last_start, last_end = stmt_start, last_code_pos
            has_token = false
            stmt_start = next_pos
            prev_ch = ""
            i = next_pos
          else
            i = i + 1
          end
        else
          i = i + 1
        end
      else
        i = i + 1
      end
    elseif ch == ";" and depth == 0 then
      if has_token then
        last_start, last_end = stmt_start, last_code_pos
      end
      has_token = false
      prev_ch = ""
      i = i + 1
      stmt_start = i
    elseif ch == '"' or ch == "'" or ch == "`" then
      if not has_token then
        stmt_start = i
        has_token = true
      end
      local j = i + 1
      while j <= n do
        local c = code:sub(j, j)
        if c == "\\" then
          j = j + 2
        elseif c == ch then
          break
        else
          j = j + 1
        end
      end
      last_code_pos = math.min(j, n)
      prev_ch = ch
      i = j + 1
    elseif ch == "/" and REGEX_PREV[prev_ch] then
      if not has_token then
        stmt_start = i
        has_token = true
      end
      local j = i + 1
      local in_class = false
      while j <= n do
        local c = code:sub(j, j)
        if c == "\\" then
          j = j + 2
        elseif c == "[" then
          in_class = true
          j = j + 1
        elseif c == "]" then
          in_class = false
          j = j + 1
        elseif c == "/" and not in_class then
          break
        elseif c == "\n" then
          break
        else
          j = j + 1
        end
      end
      while j < n and code:sub(j + 1, j + 1):match("[a-zA-Z]") do
        j = j + 1
      end
      last_code_pos = math.min(j, n)
      prev_ch = "/"
      i = j + 1
    else
      if not has_token then
        stmt_start = i
        has_token = true
      end
      if ch == "(" or ch == "[" or ch == "{" then
        depth = depth + 1
      elseif ch == ")" or ch == "]" or ch == "}" then
        depth = math.max(0, depth - 1)
      end
      last_code_pos = i
      prev_ch = ch
      i = i + 1
    end
  end

  if has_token then
    last_start, last_end = stmt_start, last_code_pos
  end
  if not last_start or not last_end or last_end < last_start then
    return nil, nil
  end
  return code:sub(1, last_start - 1), code:sub(last_start, last_end)
end

local function wrap_for_json(code)
  local prefix, last_stmt = split_last_statement(code)
  if not last_stmt then
    return code
  end
  local trimmed = vim.trim(last_stmt)
  if trimmed == "" or trimmed:sub(1, 1) == "{" then
    return code
  end
  local first_word = trimmed:match("^([%a_][%w_]*)")
  if first_word and NON_EXPR_KEYWORDS[first_word] then
    return code
  end
  if trimmed:match("^async%s+function%f[^%w_]") then
    return code
  end

  local wrapper = table.concat({
    ";(async () => {",
    "  const __r = await (",
    trimmed,
    "  );",
    "  if (__r === undefined) return;",
    "  let __v = __r;",
    '  if (__v && typeof __v.hasNext === "function" && typeof __v.next === "function") {',
    "    const __lim = __v._cursor && __v._cursor.cursorOptions && __v._cursor.cursorOptions.limit;",
    '    const __bs = (typeof config !== "undefined" && (await config.get("displayBatchSize"))) || 20;',
    "    const __max = (__lim && __lim > 0) ? __lim : __bs;",
    "    const __docs = [];",
    "    while (__docs.length < __max && (await __v.hasNext())) {",
    "      __docs.push(await __v.next());",
    "    }",
    "    __v = __docs;",
    "  }",
    "  try {",
    "    print(EJSON.stringify(__v, null, 2, { relaxed: true }));",
    "  } catch (_) {",
    "    printjson(__r);",
    "  }",
    "})();",
  }, "\n")

  if vim.trim(prefix) == "" then
    return wrapper
  end
  return prefix .. "\n" .. wrapper
end

local function may_modify_collections(code)
  return code:find("createCollection", 1, true) ~= nil
    or code:find("createView", 1, true) ~= nil
    or code:find("renameCollection", 1, true) ~= nil
    or code:find("%.drop%s*%(") ~= nil
end

function M.run(code, path, refresh)
  local mongosh_cmd = mongo.config.mongosh_cmd
  if vim.fn.executable(mongosh_cmd) == 0 then
    return vim.notify("Mongo: " .. mongosh_cmd .. " not found in PATH", vim.log.levels.ERROR)
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local active_db = detect_active_db(bufnr)
  path = path or mongo.find_env_file(bufnr)
  if not path then
    return
  end
  local env = mongo.get_selected(path)
  local uri = env and mongo.load_envs(path)[env]
  if not uri then
    return mongo.pick_env(path, function()
      M.run(code, path, refresh)
    end, { bufnr = bufnr, db_name = active_db, prefetch = false })
  end
  if type(uri) ~= "string" then
    return vim.notify("Mongo: invalid URI for env " .. env, vim.log.levels.ERROR)
  end
  if
    mongo.config.confirm_prod
    and mongo.config.prod_pattern
    and env:lower():find(mongo.config.prod_pattern:lower())
    and vim.fn.confirm("Run against " .. env .. "?", "&Yes\n&No", 2) ~= 1
  then
    return
  end
  resolve_uri_for_run(uri, env, refresh, function(resolved_uri, used_refs)
    show({ "// running on " .. env .. " ..." }, env)
    vim.system(
      { mongosh_cmd, resolved_uri, "--quiet", "--eval", wrap_for_json(code) },
      { text = true, cwd = vim.fs.dirname(path) }, -- workspace root, so load("lib/x.js") resolves
      vim.schedule_wrap(function(res)
        local stdout = vim.trim(res.stdout or "")
        local stderr = vim.trim(res.stderr or "")
        local out = stdout ~= "" and stderr ~= "" and (stdout .. "\n" .. stderr)
          or (stdout ~= "" and stdout or stderr)
        local auth_failed = out:find("AuthenticationFailed", 1, true) or out:find("bad auth", 1, true)
        if res.code ~= 0 and #used_refs > 0 and auth_failed then
          mongo.clear_op_cache(used_refs)
        end
        if res.code == 0 then
          local ddl = may_modify_collections(code)
          if ddl then
            mongo.invalidate_collections(path, env)
          end
          mongo.fetch_collections({
            bufnr = bufnr,
            path = path,
            env = env,
            db_name = active_db,
            force = ddl,
            silent = true,
          })
        end
        local formatted = pretty_json(out)
        if formatted then
          show(vim.split(formatted, "\n"), env, "json")
        else
          show(vim.split(out, "\n"), env, "javascript")
        end
      end)
    )
  end)
end

function M.select_env(arg)
  local bufnr = vim.api.nvim_get_current_buf()
  local active_db = detect_active_db(bufnr)
  local path = mongo.find_env_file(bufnr)
  if not path then
    return
  end
  if not arg or arg == "" then
    return mongo.pick_env(path, nil, { bufnr = bufnr, db_name = active_db })
  end
  if not mongo.load_envs(path)[arg] then
    return vim.notify("Mongo: unknown env " .. arg, vim.log.levels.ERROR)
  end
  mongo.set_selected(path, arg)
  vim.notify("Mongo env: " .. arg)
  mongo.prefetch_collections(bufnr, active_db)
end

function M.list_collections(path, force)
  local bufnr = vim.api.nvim_get_current_buf()
  local active_db = detect_active_db(bufnr)
  path = path or mongo.find_env_file(bufnr)
  if not path then
    return
  end
  local env = mongo.get_selected(path)
  if not env then
    return mongo.pick_env(path, function()
      M.list_collections(path, force)
    end, { bufnr = bufnr, db_name = active_db, prefetch = false })
  end

  local cached, is_fresh = mongo.get_cached_collections(bufnr, active_db)
  if force or not (cached and is_fresh) then
    vim.notify("Mongo: fetching collections for " .. (active_db or env) .. " ...", vim.log.levels.INFO)
  end

  mongo.fetch_collections({
    bufnr = bufnr,
    path = path,
    env = env,
    db_name = active_db,
    force = force,
    silent = true,
  }, function(entry, err)
    if err or not entry then
      return vim.notify("Mongo: failed to list collections: " .. tostring(err), vim.log.levels.ERROR)
    end
    local cols = entry.collections or {}
    local db_label = entry.db ~= "" and entry.db or (active_db or "db")
    if #cols == 0 then
      return vim.notify(string.format("Mongo: no collections in %s (%s)", db_label, env), vim.log.levels.INFO)
    end
    vim.ui.select(cols, {
      prompt = string.format("Collections in %s (%s)", db_label, env),
      format_item = function(item)
        if item.type and item.type ~= "collection" then
          return item.name .. " [" .. item.type .. "]"
        end
        return item.name
      end,
    }, function(choice)
      if not choice then
        return
      end
      local expr = mongo.collection_expr(choice.name)
      if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].modifiable and vim.api.nvim_get_current_buf() == bufnr then
        vim.api.nvim_put({ expr }, "c", true, true)
      else
        vim.fn.setreg('"', expr)
        vim.notify("Mongo: yanked " .. expr, vim.log.levels.INFO)
      end
    end)
  end)
end

return M
