local bind = require("keymap.bind")
local map_callback = bind.map_callback

return {
	["n|<A-q>"] = map_callback(function()
			if vim.fn.tabpagenr("$") > 1 then
				vim.cmd("tabclose")
			else
				vim.cmd("BufDel")
			end
		end)
		:with_noremap()
		:with_silent()
		:with_desc("tab/buffer: Close current"),
}
