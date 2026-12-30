-- Startup entrypoint for mongo.nvim.
if vim.g.loaded_mongo_nvim then
  return
end
vim.g.loaded_mongo_nvim = 1

vim.api.nvim_create_user_command("MongoRun", function(opts)
  local lines = vim.api.nvim_buf_get_lines(0, opts.line1 - 1, opts.line2, false)
  require("mongo.runner").run(table.concat(lines, "\n"), nil, opts.bang)
end, { range = "%", bang = true, desc = "Run buffer or selected lines in mongosh (! refreshes 1Password secrets)" })

vim.api.nvim_create_user_command("MongoEnv", function(opts)
  require("mongo.runner").select_env(opts.args)
end, {
  nargs = "?",
  complete = function()
    local mongo = require("mongo")
    return mongo.env_names(mongo.find_env_file(0, true))
  end,
  desc = "Select Mongo environment for this workspace",
})

vim.api.nvim_create_user_command("MongoCollections", function(opts)
  require("mongo.runner").list_collections(nil, opts.bang)
end, { bang = true, desc = "List collections in the active MongoDB database (! refreshes cache)" })

-- Register default buffer autocmds; calling require("mongo").setup(...) replaces this augroup.
local group = vim.api.nvim_create_augroup("MongoNvim", { clear = true })
vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
  group = group,
  pattern = "*.mongodb.js",
  callback = function(ev)
    require("mongo").attach(ev.buf)
  end,
})
