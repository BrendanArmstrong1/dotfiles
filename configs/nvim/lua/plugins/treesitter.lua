-- Migrated for Neovim 0.12. nvim-treesitter master is frozen; use main branch.
-- Requires: tree-sitter CLI in PATH (pacman -S tree-sitter)
-- Playground removed: :InspectTree is now built-in.

return {
	{
		"nvim-treesitter/nvim-treesitter",
		branch = "main",
		build = ":TSUpdate",
		-- Load eagerly: highlighting is wired via FileType autocmd (fires before BufReadPost)
		lazy = false,
		dependencies = {
			{
				"nvim-treesitter/nvim-treesitter-context",
				opts = {
					enable = true,
					max_lines = 3,
				},
			},
			{
				"andymass/vim-matchup",
				init = function()
					vim.g.matchup_matchparen_offscreen = { method = "popup" }
				end,
			},
		},
		init = function()
			-- highlight and indentexpr are no longer setup() options in the new main branch.
			local no_indent = { python = true, markdown = true }
			vim.api.nvim_create_autocmd("FileType", {
				callback = function(ev)
					local ok, stats = pcall(vim.uv.fs_stat, vim.api.nvim_buf_get_name(ev.buf))
					if ok and stats and stats.size > 10000 * 1024 then
						vim.notify("Tree-sitter disabled (file too large)", vim.log.levels.INFO)
						return
					end
					pcall(vim.treesitter.start)
					if not no_indent[vim.bo[ev.buf].filetype] then
						vim.bo[ev.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
					end
				end,
			})
		end,
		config = function()
			-- install() is idempotent; skips parsers that are already current
			require("nvim-treesitter").install({
				"bash", "html", "javascript", "json", "lua", "c", "rust",
				"latex", "typst", "markdown", "markdown_inline", "python",
				"query", "regex", "tsx", "typescript", "vim", "yaml",
			})
		end,
	},

	-- Context-aware commentstring (standalone; no nvim-treesitter dependency)
	{
		"JoosepAlviste/nvim-ts-context-commentstring",
		lazy = true,
		init = function()
			vim.g.skip_ts_context_commentstring_module = true
		end,
		opts = { enable_autocmd = false },
	},

	-- Textobjects: main branch required for 0.12 compat
	-- API changed: keymaps are now individual function calls, not declarative tables
	{
		"nvim-treesitter/nvim-treesitter-textobjects",
		branch = "main",
		event = "BufReadPost",
		dependencies = { "nvim-treesitter/nvim-treesitter" },
		config = function()
			require("nvim-treesitter-textobjects").setup({ move = { set_jumps = true } })

			local move = require("nvim-treesitter-textobjects.move")
			local repeat_move = require("nvim-treesitter-textobjects.repeatable_move")

			vim.keymap.set({ "n", "x", "o" }, ";", repeat_move.repeat_last_move_next)
			vim.keymap.set({ "n", "x", "o" }, ",", repeat_move.repeat_last_move_previous)
			vim.keymap.set({ "n", "x", "o" }, "f", repeat_move.builtin_f_expr, { expr = true })
			vim.keymap.set({ "n", "x", "o" }, "F", repeat_move.builtin_F_expr, { expr = true })
			vim.keymap.set({ "n", "x", "o" }, "t", repeat_move.builtin_t_expr, { expr = true })
			vim.keymap.set({ "n", "x", "o" }, "T", repeat_move.builtin_T_expr, { expr = true })

			-- goto function
			vim.keymap.set({ "n", "x", "o" }, "]]", function() move.goto_next_start("@function.outer", "textobjects") end)
			vim.keymap.set({ "n", "x", "o" }, "][", function() move.goto_next_end("@function.outer", "textobjects") end)
			vim.keymap.set({ "n", "x", "o" }, "[[", function() move.goto_previous_start("@function.outer", "textobjects") end)
			vim.keymap.set({ "n", "x", "o" }, "[]", function() move.goto_previous_end("@function.outer", "textobjects") end)
			-- goto class
			vim.keymap.set({ "n", "x", "o" }, "]m", function() move.goto_next_start("@class.outer", "textobjects") end, { desc = "Next class start" })
			vim.keymap.set({ "n", "x", "o" }, "]M", function() move.goto_next_end("@class.outer", "textobjects") end)
			vim.keymap.set({ "n", "x", "o" }, "[m", function() move.goto_previous_start("@class.outer", "textobjects") end)
			vim.keymap.set({ "n", "x", "o" }, "[M", function() move.goto_previous_end("@class.outer", "textobjects") end)
		end,
	},
}
