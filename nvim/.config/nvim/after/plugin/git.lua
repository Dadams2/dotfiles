require("diffview").setup()

vim.keymap.set("n", "<leader>dd", function()
	if next(require("diffview.lib").views) == nil then
		vim.cmd("DiffviewOpen")
	else
		vim.cmd("DiffviewClose")
	end
end, { desc = "[D]iff view toggle" })

vim.keymap.set("n", "<leader>dh", "<cmd>DiffviewFileHistory %<CR>", { desc = "[D]iff file [H]istory" })
vim.keymap.set("n", "<leader>dH", "<cmd>DiffviewFileHistory<CR>", { desc = "[D]iff repo [H]istory" })

local gitsigns = require("gitsigns")

gitsigns.setup({
	on_attach = function(bufnr)
		local function map(lhs, rhs, desc)
			vim.keymap.set("n", lhs, rhs, { buffer = bufnr, desc = desc })
		end

		map("]h", function()
			gitsigns.nav_hunk("next")
		end, "Next git hunk")
		map("[h", function()
			gitsigns.nav_hunk("prev")
		end, "Previous git hunk")
		map("<leader>hp", gitsigns.preview_hunk_inline, "[H]unk [P]review")
		map("<leader>hs", gitsigns.stage_hunk, "[H]unk [S]tage")
		map("<leader>hr", gitsigns.reset_hunk, "[H]unk [R]eset (discard change)")
		map("<leader>hR", gitsigns.reset_buffer, "[H]unk [R]eset whole buffer")
		map("<leader>hb", gitsigns.blame_line, "[H]unk [B]lame line")
		map("<leader>hB", gitsigns.toggle_current_line_blame, "[H]unk toggle inline [B]lame")
	end,
})
