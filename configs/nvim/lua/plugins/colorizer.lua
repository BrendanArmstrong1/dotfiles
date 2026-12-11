return {
	{
		"catgoose/nvim-colorizer.lua",
		cmd = {
			"ColorizerAttachToBuffer",
			"ColorizerToggle",
		},
		-- #661
    -- Blue
		config = function()
			require("colorizer").setup({ user_default_options = { names = false } })
		end,
	},
}
