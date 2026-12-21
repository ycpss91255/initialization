return {
	on_attach = function(bufnr)
		local api = require("nvim-tree.api")

		local function opts(desc)
			return { desc = "nvim-tree: " .. desc, buffer = bufnr, noremap = true, silent = true, nowait = true }
		end

		-- default mappings
		api.map.on_attach.default(bufnr)

		-- custom mappings (open in new tab, or jump to existing tab if already open)
		vim.keymap.set("n", "<CR>", api.node.open.tab_drop, opts("Open: Tab Drop"))
		vim.keymap.set("n", "o", api.node.open.tab_drop, opts("Open: Tab Drop"))
		vim.keymap.set("n", "l", api.node.open.tab_drop, opts("Open: Tab Drop"))
		vim.keymap.set("n", "<2-LeftMouse>", api.node.open.tab_drop, opts("Open: Tab Drop"))
	end,
	view = {
		side = "right",
	},
}
