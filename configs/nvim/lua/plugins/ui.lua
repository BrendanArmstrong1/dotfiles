return {

  {
    "mbbill/undotree",
    keys = { { "<leader>u", "<cmd>UndotreeToggle<cr>", desc = "undotree" } },
  },

  -- scrollbar
  {
    "petertriho/nvim-scrollbar",
    event = "BufReadPost",
    config = function()
      local scrollbar = require("scrollbar")
      local colors = require("tokyonight.colors").setup()
      -- nvim-scrollbar v2 config (see the plugin's docs/migration.md)
      scrollbar.setup({
        exclude = { filetypes = { prompt = true, noice = true, notify = true } },
        scrollbar = {
          thumb = { highlight = { bg = colors.bg_highlight } },
        },
        marks = {
          Search = { highlight = { fg = colors.orange } },
          Error = { highlight = { fg = colors.error } },
          Warn = { highlight = { fg = colors.warning } },
          Info = { highlight = { fg = colors.info } },
          Hint = { highlight = { fg = colors.hint } },
          Misc = { highlight = { fg = colors.purple } },
        },
      })
    end,
  },

  -- active indent guide and indent text objects
  {
    "echasnovski/mini.indentscope",
    version = false, -- wait till new 0.7.0 release to put it back on semver
    event = { "BufReadPre", "BufNewFile" },
    opts = {
      symbol = "▏",
      -- symbol = "│",
      options = {
        border = "top",
        try_as_border = false,
        indent_at_cursor = true,
      },
      mappings = {
        -- Textobjects
        object_scope = "ii",
        object_scope_with_border = "ai",

        -- Motions (jump to respective border line; if not present - body line)
        goto_top = "[;",
        goto_bottom = "];",
      },
    },
    init = function()
      local function toggle_indent_scope()
        if vim.b.miniindentscope_disable then
          vim.b.miniindentscope_disable = false
        else
          vim.b.miniindentscope_disable = true
        end
      end
      vim.api.nvim_create_user_command("ToggleIndentScope", function ()
        toggle_indent_scope()
      end, {})
      vim.api.nvim_create_autocmd("FileType", {
        pattern = { "help", "alpha", "dashboard", "neo-tree", "Trouble", "lazy", "mason" },
        callback = function()
          vim.b.miniindentscope_disable = true
        end,
      })
    end,
    config = function(_, opts)
      require("mini.indentscope").setup(opts)
    end,
  },

  -- style windows with different colorschemes
  {
    "folke/styler.nvim",
    event = "VeryLazy",
    opts = {
      themes = {
        markdown = { colorscheme = "tokyonight-storm" },
        help = { colorscheme = "oxocarbon", background = "dark" },
      },
    },
  },
}
