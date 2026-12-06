local blink = require("blink.cmp")

-- On hosts that can't download blink's prebuilt Rust matcher, install-alma.sh writes the
-- implementation to use ("prefer_rust" if it built the matcher with cargo, else "lua").
local fuzzy = nil
local fuzzy_impl_file = vim.fn.stdpath("data") .. "/blink-fuzzy-impl"
if vim.uv.fs_stat(fuzzy_impl_file) then
    fuzzy = {
        implementation = vim.trim(vim.fn.readfile(fuzzy_impl_file)[1] or "lua"),
        prebuilt_binaries = { download = false },
    }
end

blink.setup({
    fuzzy = fuzzy,
    keymap = {
        preset = 'default',
        ["<C-K>"] = { "select_prev", "fallback" },
        ["<C-J>"] = { "select_next", "fallback" },
        ["<Tab>"] = { "select_next", "fallback" },
        ["<CR>"] = { "select_and_accept", "fallback" },
        ["<C-Space>"] = { "select_and_accept", "fallback" },
    },
    appearance = {
        -- 'mono' (default) for 'Nerd Font Mono' or 'normal' for 'Nerd Font'
        -- Adjusts spacing to ensure icons are aligned
        nerd_font_variant = 'mono'
    },

    completion = {
        accept = {
            auto_brackets = { enabled = false }
        }
    },

    -- Default list of enabled providers defined so that you can extend it
    -- elsewhere in your config, without redefining it, due to `opts_extend`
    snippets = { preset = "luasnip" },
    sources = {
        -- add lazydev to your completion providers
        default = { "lazydev", "lsp", "path", "snippets", "buffer" },
        providers = {
          lazydev = {
            name = "LazyDev",
            module = "lazydev.integrations.blink",
            -- make lazydev completions top priority (see `:h blink.cmp`)
            score_offset = 100,
          },
        },
      },


    cmdline = {
        keymap = { preset = 'cmdline' },
        completion = { menu = { auto_show = true } },
    },

})

