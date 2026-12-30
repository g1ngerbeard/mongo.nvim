-- mongo.nvim: MongoDB (mongosh) playground, environment/1Password manager,
-- and live collection metadata cache for Neovim.
local M = {}

local uv = vim.uv or vim.loop

local OP_PATTERN = "%${(op://[^}]+)}"
local COLLECTIONS_MARKER = "__MONGO_COLS__"

local DEFAULT_CONFIG = {
  env_file = ".mongo-envs.json",
  pattern = "*.mongodb.js",
  mongosh_cmd = "mongosh",
  op_cmd = "op",
  confirm_prod = true,
  prod_pattern = "prod",
  collections_ttl_ms = 5 * 60 * 1000,
  failure_backoff_ms = 30 * 1000,
  fetch_timeout_ms = 15 * 1000,
  completion_fallback_timeout_ms = 2500,
  result_split = "botright",
  keymaps = {
    run = "<leader>mr",
    env = "<leader>me",
    collections = "<leader>mc",
    hover = "K",
  },
}

M.config = vim.deepcopy(DEFAULT_CONFIG)

local selected = {} -- env file path -> selected environment name
local op_cache = {} -- op://... reference -> resolved secret value
local collections_cache = {} -- cache_key -> { db, collections, env, fetched_at, failed_at, err }
local in_flight = {} -- cache_key -> { callbacks = { { fn = fn, active = true }, ... } }
local attached_bufs = {} -- bufnr -> true

local function cache_key(path, env, db_name)
  return path .. "\0" .. env .. "\0" .. (db_name or "")
end

local function glob_to_lua_pattern(glob)
  local escaped = glob:gsub("([%^%$%(%)%%%.%[%]%+%-%?%*])", function(ch)
    if ch == "*" then
      return ".*"
    elseif ch == "?" then
      return "."
    end
    return "%" .. ch
  end)
  return "^" .. escaped .. "$"
end

function M.is_mongo_buf(bufnr)
  bufnr = bufnr or 0
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return false
  end
  local base = vim.fs.basename(name)
  local pat = M.config.pattern
  if type(pat) == "table" then
    for _, p in ipairs(pat) do
      if base:match(glob_to_lua_pattern(p)) then
        return true
      end
    end
    return false
  end
  return base:match(glob_to_lua_pattern(pat)) ~= nil
end

function M.is_valid_js_ident(name)
  return type(name) == "string" and name:match("^[%a_%$][%w_%$]*$") ~= nil
end

function M.collection_expr(name)
  if M.is_valid_js_ident(name) then
    return "db." .. name
  end
  return "db.getCollection(" .. vim.json.encode(name) .. ")"
end

-- Find the env file by walking up from the given buffer's directory (or cwd).
function M.find_env_file(bufnr, silent)
  bufnr = bufnr or 0
  local name = vim.api.nvim_buf_get_name(bufnr)
  local start = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
  local path = vim.fs.find(M.config.env_file, { upward = true, path = start })[1]
  if not path and not silent then
    vim.notify("Mongo: no " .. M.config.env_file .. " found above " .. start, vim.log.levels.ERROR)
  end
  return path
end

function M.load_envs(path, silent)
  if not path then
    return {}
  end
  local f = io.open(path, "r")
  if not f then
    return {}
  end
  local text = f:read("*a")
  f:close()
  local ok, envs = pcall(vim.json.decode, text)
  if not ok or type(envs) ~= "table" then
    if not silent then
      vim.notify("Mongo: invalid JSON in " .. path, vim.log.levels.ERROR)
    end
    return {}
  end
  return envs
end

function M.env_names(path)
  local names = vim.tbl_keys(M.load_envs(path, true))
  table.sort(names)
  return names
end

function M.get_selected(path)
  return path and selected[path] or nil
end

function M.get_selected_env(bufnr)
  local path = M.find_env_file(bufnr, true)
  if not path then
    return nil, nil
  end
  return path, selected[path]
end

function M.set_selected(path, env)
  selected[path] = env
end

function M.clear_op_cache(refs)
  if not refs then
    op_cache = {}
    return
  end
  for _, ref in ipairs(refs) do
    op_cache[ref] = nil
  end
end

-- Resolve ${op://...} placeholders in a MongoDB URI using 1Password CLI (`op`).
-- opts: { refresh?: boolean, silent?: boolean, on_status?: fun(msg: string), on_error?: fun(err: string) }
function M.resolve_uri(uri, env, opts, on_done)
  opts = opts or {}
  local refs = {}
  local missing = {}
  local seen = {}
  for ref in uri:gmatch(OP_PATTERN) do
    if not seen[ref] then
      seen[ref] = true
      table.insert(refs, ref)
      if opts.refresh or op_cache[ref] == nil then
        table.insert(missing, ref)
      end
    end
  end

  local function finish()
    local resolved = uri:gsub(OP_PATTERN, function(ref)
      return op_cache[ref]
    end)
    on_done(resolved, refs)
  end

  local function fail(msg)
    if opts.on_error then
      opts.on_error(msg)
    elseif not opts.silent then
      vim.notify("Mongo: " .. msg, vim.log.levels.ERROR)
    end
  end

  if #missing == 0 then
    return finish()
  end

  local op_cmd = M.config.op_cmd
  if vim.fn.executable(op_cmd) == 0 then
    return fail(op_cmd .. " (1Password CLI) not found in PATH")
  end

  local sep = string.format("__MONGO_OP_SEP_%d_%d__", uv.hrtime(), math.random(100000, 999999))
  local parts = {}
  for _, ref in ipairs(missing) do
    table.insert(parts, "{{ " .. ref .. " }}")
  end
  local template = sep .. table.concat(parts, sep) .. sep

  local tmp = vim.fn.tempname()
  local f, open_err = io.open(tmp, "w")
  if not f then
    return fail("failed to write temp file: " .. tostring(open_err))
  end
  f:write(template)
  f:close()

  if opts.on_status then
    opts.on_status("// resolving 1Password secrets for " .. env .. " ...")
  end

  vim.system(
    { op_cmd, "inject", "-i", tmp },
    { text = true },
    vim.schedule_wrap(function(res)
      os.remove(tmp)
      if res.code ~= 0 then
        local raw = (res.stderr and res.stderr ~= "" and res.stderr) or res.stdout or ("exit code " .. res.code)
        return fail("failed to resolve 1Password secret: " .. vim.trim(raw))
      end
      local values = vim.split(res.stdout or "", sep, { plain = true })
      if #values ~= #missing + 2 then
        return fail("unexpected output from op inject")
      end
      for i, ref in ipairs(missing) do
        op_cache[ref] = values[i + 1]
      end
      finish()
    end)
  )
end

local function build_collections_script(db_name)
  local target_expr = "db"
  if db_name and db_name ~= "" then
    target_expr = "db.getSiblingDB(" .. vim.json.encode(db_name) .. ")"
  end
  return table.concat({
    ";(async () => {",
    "  const __d = " .. target_expr .. ";",
    "  let __cols;",
    "  try {",
    "    const __infos = await __d.getCollectionInfos({}, { nameOnly: true, authorizedCollections: true });",
    '    __cols = __infos.map(c => ({ name: c.name, type: c.type || "collection" }));',
    "  } catch (_) {",
    "    const __names = await __d.getCollectionNames();",
    '    __cols = __names.map(n => ({ name: n, type: "collection" }));',
    "  }",
    "  __cols.sort((a, b) => a.name.localeCompare(b.name));",
    "  const __dbName = await __d.getName();",
    '  print("' .. COLLECTIONS_MARKER .. '" + JSON.stringify({ db: __dbName, collections: __cols }));',
    "})();",
  }, "\n")
end

local function parse_collections_output(stdout)
  if not stdout or stdout == "" then
    return nil
  end
  local marker_len = #COLLECTIONS_MARKER
  for _, line in ipairs(vim.split(stdout, "\n", { plain = true })) do
    local pos = line:find(COLLECTIONS_MARKER, 1, true)
    if pos then
      local payload = line:sub(pos + marker_len)
      local ok, data = pcall(vim.json.decode, payload)
      if ok and type(data) == "table" and type(data.collections) == "table" then
        return data
      end
    end
  end
  return nil
end

function M.get_cached_collections(bufnr, db_name)
  local path, env = M.get_selected_env(bufnr)
  if not path or not env then
    return nil, false, nil
  end
  local key = cache_key(path, env, db_name)
  local entry = collections_cache[key]
  if not entry then
    return nil, false, env
  end
  local now = uv.now()
  local is_fresh = entry.fetched_at ~= nil and (now - entry.fetched_at) < M.config.collections_ttl_ms
  return entry, is_fresh, env
end

function M.invalidate_collections(path, env)
  if not path then
    collections_cache = {}
    return
  end
  local prefix = env and (path .. "\0" .. env .. "\0") or (path .. "\0")
  for k in pairs(collections_cache) do
    if k:sub(1, #prefix) == prefix then
      collections_cache[k] = nil
    end
  end
end

-- Fetch collection names for the active environment (and optional sibling db_name).
-- Returns a cancel() function that detaches on_done without aborting the background cache fill.
function M.fetch_collections(opts, on_done)
  opts = opts or {}
  local bufnr = opts.bufnr or 0
  local silent = opts.silent ~= false
  local force = opts.force == true
  local db_name = opts.db_name

  local function emit(entry, err)
    if on_done then
      on_done(entry, err)
    end
  end

  local mongosh_cmd = M.config.mongosh_cmd
  if vim.fn.executable(mongosh_cmd) == 0 then
    local msg = mongosh_cmd .. " not found in PATH"
    if not silent then
      vim.notify("Mongo: " .. msg, vim.log.levels.ERROR)
    end
    emit(nil, msg)
    return function() end
  end

  local path = opts.path or M.find_env_file(bufnr, silent)
  if not path then
    emit(nil, "no " .. M.config.env_file .. " found")
    return function() end
  end

  local env = opts.env or selected[path]
  if not env then
    emit(nil, "no environment selected")
    return function() end
  end

  local uri = M.load_envs(path, silent)[env]
  if type(uri) ~= "string" then
    local msg = "invalid URI for env " .. env
    if not silent then
      vim.notify("Mongo: " .. msg, vim.log.levels.ERROR)
    end
    emit(nil, msg)
    return function() end
  end

  local key = cache_key(path, env, db_name)
  local existing = collections_cache[key]
  local now = uv.now()

  if not force and existing then
    if existing.fetched_at and (now - existing.fetched_at) < M.config.collections_ttl_ms then
      emit(existing, nil)
      return function() end
    end
    if silent and existing.failed_at and (now - existing.failed_at) < M.config.failure_backoff_ms then
      emit(existing.collections and existing or nil, existing.err)
      return function() end
    end
  end

  local token = { fn = on_done, active = true }
  local function cancel()
    token.active = false
  end

  if in_flight[key] then
    table.insert(in_flight[key].callbacks, token)
    return cancel
  end

  local flight = { callbacks = { token } }
  in_flight[key] = flight

  local function settle(entry, err)
    in_flight[key] = nil
    for _, cb in ipairs(flight.callbacks) do
      if cb.active and cb.fn then
        cb.fn(entry, err)
      end
    end
  end

  local function fail(err_msg)
    local prev = collections_cache[key]
    collections_cache[key] = {
      db = prev and prev.db or db_name,
      collections = prev and prev.collections or nil,
      env = env,
      fetched_at = prev and prev.fetched_at or nil,
      failed_at = uv.now(),
      err = err_msg,
    }
    if not silent then
      vim.notify("Mongo: failed to list collections: " .. err_msg, vim.log.levels.ERROR)
    end
    settle(nil, err_msg)
  end

  M.resolve_uri(uri, env, {
    refresh = opts.refresh,
    silent = true,
    on_error = function(err_msg)
      fail(err_msg)
    end,
  }, function(resolved_uri, used_refs)
    local script = build_collections_script(db_name)
    vim.system(
      { mongosh_cmd, resolved_uri, "--quiet", "--norc", "--eval", script },
      { text = true, cwd = vim.fs.dirname(path), timeout = M.config.fetch_timeout_ms },
      vim.schedule_wrap(function(res)
        local stdout = res.stdout or ""
        local stderr = vim.trim(res.stderr or "")
        local parsed = parse_collections_output(stdout)
        if res.code == 0 and parsed then
          local entry = {
            db = parsed.db or db_name or "",
            collections = parsed.collections,
            env = env,
            fetched_at = uv.now(),
          }
          collections_cache[key] = entry
          if (not db_name or db_name == "") and entry.db ~= "" then
            collections_cache[cache_key(path, env, entry.db)] = entry
          end
          settle(entry, nil)
          return
        end

        local out = vim.trim(stdout) ~= "" and stderr ~= "" and (vim.trim(stdout) .. "\n" .. stderr)
          or (stderr ~= "" and stderr or vim.trim(stdout))
        if out == "" then
          out = mongosh_cmd .. " exited with code " .. tostring(res.code)
        end
        local auth_failed = out:find("AuthenticationFailed", 1, true) or out:find("bad auth", 1, true)
        if #used_refs > 0 and auth_failed then
          M.clear_op_cache(used_refs)
        end
        fail(out)
      end)
    )
  end)

  return cancel
end

function M.prefetch_collections(bufnr, db_name)
  local path, env = M.get_selected_env(bufnr)
  if not path or not env then
    return
  end
  M.fetch_collections({
    bufnr = bufnr or 0,
    path = path,
    env = env,
    db_name = db_name,
    silent = true,
  })
end

function M.pick_env(path, on_done, opts)
  opts = opts or {}
  vim.ui.select(M.env_names(path), { prompt = "Mongo environment" }, function(name)
    if not name then
      return
    end
    selected[path] = name
    vim.notify("Mongo env: " .. name)
    if opts.prefetch ~= false then
      M.fetch_collections({
        bufnr = opts.bufnr or 0,
        path = path,
        env = name,
        db_name = opts.db_name,
        silent = true,
      })
    end
    if on_done then
      on_done(name)
    end
  end)
end

local function detect_active_db(bufnr, row)
  local ok, completion = pcall(require, "mongo.completion")
  if ok and completion.detect_buffer_db then
    return completion.detect_buffer_db(bufnr, row)
  end
  return nil
end

function M.attach(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local km = M.config.keymaps
  if type(km) == "table" then
    local map = function(mode, lhs, rhs, desc)
      if lhs and lhs ~= "" then
        vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, desc = desc })
      end
    end
    map("n", km.run, "<cmd>MongoRun<cr>", "Mongo: run file")
    map("x", km.run, ":MongoRun<cr>", "Mongo: run selected lines")
    map("n", km.env, "<cmd>MongoEnv<cr>", "Mongo: switch environment")
    map("n", km.collections, "<cmd>MongoCollections<cr>", "Mongo: list collections")
    if km.hover and km.hover ~= "" then
      map("n", km.hover, function()
        require("mongo.completion").hover()
      end, "Mongo: hover docs")
    end
  end
  attached_bufs[bufnr] = true
  M.prefetch_collections(bufnr, detect_active_db(bufnr, vim.api.nvim_buf_line_count(bufnr)))
end

function M._register_autocmds()
  local group = vim.api.nvim_create_augroup("MongoNvim", { clear = true })
  vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
    group = group,
    pattern = M.config.pattern,
    callback = function(ev)
      M.attach(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      attached_bufs[ev.buf] = nil
    end,
  })
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", vim.deepcopy(DEFAULT_CONFIG), opts or {})
  M._register_autocmds()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and not attached_bufs[bufnr] and M.is_mongo_buf(bufnr) then
      M.attach(bufnr)
    end
  end
end

return M
