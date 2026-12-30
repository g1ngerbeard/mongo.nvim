# mongo.nvim

A lightweight MongoDB (`mongosh`) playground plugin for Neovim with multi-environment support, 1Password secret resolution, pretty-printed EJSON output, and context-aware autocomplete & hover hints (including live database collection names).

## Features

- **Run `*.mongodb.js` buffers or visual selections** directly through `mongosh` with automatic EJSON/JSON pretty-printing in a scratch split window.
- **Workspace environments (`.mongo-envs.json`)** discovered upward from the current buffer, with optional safety confirmation for production environments.
- **1Password CLI (`op`) secret injection** for `${op://vault/item/field}` placeholders in connection URIs, cached in memory and refreshable on demand (`:MongoRun!`).
- **Context-aware autocomplete (`blink.cmp`) & hover docs (`K`)**:
  - Live collection & view names from the active database (cached & prefetched in the background, supporting `use("...")`, `use <db>`, `db.getSiblingDB("...")`, `db.getCollection("...")`, `db["..."]`, `$lookup` `from`, `$unionWith` `coll`, `$merge` `into`, `$out`, and `createView`).
  - Methods for `db`, collections, cursors, `Mongo`, `rs`, `sh`, and `EJSON`.
  - Shell globals, BSON constructors (`ObjectId`, `ISODate`, `Decimal128`, etc.), and `$` / `$$` query, update, and aggregation operators.
- **Collection picker (`:MongoCollections`)** to browse/search collections in the active database and insert `db.<collection>` (or `db.getCollection("<name>")` for hyphenated/dotted names).
- **Zero Lua dependencies** (optional `blink.cmp` integration).

## Requirements

- **Neovim >= 0.10**
- **[`mongosh`](https://www.mongodb.com/docs/mongodb-shell/)** in `PATH`
- **Optional:** [`op`](https://developer.1password.com/docs/cli/) (1Password CLI) if you use `${op://...}` placeholders in `.mongo-envs.json`
- **Optional:** [`saghen/blink.cmp`](https://github.com/saghen/blink.cmp) for autocomplete

## Installation

### [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{
  "g1ngerbeard/mongo.nvim",
  opts = {}, -- optional; works out of the box with defaults
}
```

### With `blink.cmp` autocomplete

```lua
{
  {
    "g1ngerbeard/mongo.nvim",
    opts = {},
  },
  {
    "saghen/blink.cmp",
    opts = {
      sources = {
        default = { "mongo" },
        providers = {
          mongo = {
            name = "MongoDB",
            module = "mongo.completion",
            score_offset = 100,
            async = true,
            timeout_ms = 5000,
            enabled = function()
              return require("mongo").is_mongo_buf(0)
            end,
          },
        },
      },
    },
  },
}
```

## Workspace Setup (`.mongo-envs.json`)

Create a `.mongo-envs.json` file at the root of your workspace (remember to add it to your project's `.gitignore` if it contains credentials):

```json
{
  "local": "mongodb://localhost:27017/mydb",
  "staging": "mongodb+srv://app:${op://Engineering/mongo-staging/password}@staging.example.mongodb.net/mydb",
  "prod": "mongodb+srv://readonly:${op://Engineering/mongo-prod/password}@prod.example.mongodb.net/mydb"
}
```

- Values may contain `${op://vault/item/field}` placeholders, which are resolved via `op inject` and cached for the Neovim session.
- Use `:MongoRun!` to force re-resolving 1Password secrets (secrets are also invalidated automatically on `AuthenticationFailed` / `bad auth` errors).
- Running queries against an environment whose name matches `prod` (configurable via `confirm_prod` / `prod_pattern`) prompts for confirmation.
- `mongosh` runs with `cwd` set to the directory containing `.mongo-envs.json`, so `load("lib/helpers.js")` resolves relative to the workspace root.

## Commands

| Command | Description |
| --- | --- |
| `:MongoRun` | Run the entire buffer (or visual range) in `mongosh` |
| `:MongoRun!` | Same as `:MongoRun`, refreshing cached 1Password secrets first |
| `:MongoEnv [name]` | Switch the active environment (opens picker if `name` is omitted) |
| `:MongoCollections` | Browse collections in the active database and insert the selected expression |
| `:MongoCollections!` | Force-refresh cached collection names from the database and open the picker |
| `:checkhealth mongo` | Verify Neovim version, `mongosh`, `op`, `blink.cmp`, and `.mongo-envs.json` |

## Default Keymaps (`*.mongodb.js`)

| Mode | Keymap | Action |
| --- | --- | --- |
| `n` | `<leader>mr` | Run current file (`:MongoRun`) |
| `x` | `<leader>mr` | Run selected lines (`:MongoRun`) |
| `n` | `<leader>me` | Switch environment (`:MongoEnv`) |
| `n` | `<leader>mc` | List/insert collections (`:MongoCollections`) |
| `n` | `K` | Show hover documentation (methods, operators, collections, active `db`) |

## Configuration

Call `require("mongo").setup(opts)` (or pass `opts` in `lazy.nvim`) to override any default:

```lua
require("mongo").setup({
  env_file = ".mongo-envs.json",
  pattern = "*.mongodb.js", -- string or string[]
  mongosh_cmd = "mongosh",
  op_cmd = "op",
  confirm_prod = true,
  prod_pattern = "prod", -- case-insensitive Lua pattern matched against env name
  collections_ttl_ms = 5 * 60 * 1000,
  failure_backoff_ms = 30 * 1000,
  fetch_timeout_ms = 15 * 1000,
  completion_fallback_timeout_ms = 2500,
  result_split = "botright",
  keymaps = { -- set to false to disable all buffer keymaps, or set individual keys to false
    run = "<leader>mr",
    env = "<leader>me",
    collections = "<leader>mc",
    hover = "K",
  },
})
```

## License

MIT — see [LICENSE](LICENSE).
