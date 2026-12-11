local M = { "folke/trouble.nvim" }

M.cmd = { "Trouble" } -- lazy loads on this command
M.ft = { "fzf" }
M.branch = "main"

-- stylua: ignore
M.keys = {
	{ "<leader>xx", "<CMD>Trouble diagnostics toggle<cr>", desc = "Toggle Trouble" },
	{ "<leader>xb", "<CMD>Trouble diagnostics toggle filter.buf=0<CR>", desc = "Trouble buffer diagnostics" },
	{ "<leader>xs", "<CMD>Trouble symbols toggle focus=false win.position=right<CR>", desc = "Trouble symbols toggle" },
	{ "<leader>xl", "<CMD>Trouble loclist toggle<CR>", desc = "Trouble loclist" },
	{ "<leader>xq", "<CMD>Trouble qflist toggle<CR>", desc = "Trouble quickfix" },
	{ "gR", "<CMD>Trouble lsp toggle focus=false<CR>", desc = "Trouble lsp_references" },
}

-- Trouble v3 config. Options left out match the v3 defaults
-- (auto_preview, multiline, indent guides, no auto open/close, devicons).
-- See :h trouble.nvim-trouble-configuration
M.opts = {
	focus = true, -- v1 focused the list when opened
	win = {
		position = "bottom",
		size = 25, -- height for bottom/top, width for left/right
	},
	-- stylua: ignore
	keys = {
		Q         = "close",
		["<tab>"] = "jump",
		l         = "jump_close", -- "o" does this by default too
		j         = "next", -- move between items, skipping file headers
		k         = "prev",
	},
	modes = {
		-- jump straight to the definition when there's only one
		lsp_definitions = { auto_jump = true },
		lsp_references = { params = { include_declaration = true } },
	},
}

return M
