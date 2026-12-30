-- Health checks for mongo.nvim (:checkhealth mongo).
local M = {}

function M.check()
  local health = vim.health
  local mongo = require("mongo")

  health.start("mongo.nvim")

  if vim.fn.has("nvim-0.10") == 1 then
    health.ok("Neovim >= 0.10")
  else
    health.error("Neovim >= 0.10 is required (for vim.system / vim.uv)")
  end

  local mongosh = mongo.config.mongosh_cmd
  if vim.fn.executable(mongosh) == 1 then
    local res = vim.system({ mongosh, "--version" }, { text = true, timeout = 3000 }):wait()
    local ver = res.code == 0 and vim.trim(res.stdout or "") or "unknown version"
    health.ok(mongosh .. " found (" .. ver .. ")")
  else
    health.error(mongosh .. " not found in PATH (required to run queries and list collections)")
  end

  local op = mongo.config.op_cmd
  if vim.fn.executable(op) == 1 then
    health.ok(op .. " (1Password CLI) found")
  else
    health.info(op .. " (1Password CLI) not found in PATH (only needed for ${op://...} placeholders)")
  end

  local has_blink = pcall(require, "blink.cmp")
  if has_blink then
    health.ok("blink.cmp detected (configure mongo.completion source for autocomplete)")
  else
    health.info("blink.cmp not detected (optional; hover docs, :MongoRun, and :MongoCollections still work)")
  end

  local env_file = mongo.find_env_file(0, true)
  if env_file then
    local envs = mongo.env_names(env_file)
    health.ok("Found " .. env_file .. " (" .. #envs .. " environment(s): " .. table.concat(envs, ", ") .. ")")
  else
    health.info("No " .. mongo.config.env_file .. " found above current directory")
  end
end

return M
