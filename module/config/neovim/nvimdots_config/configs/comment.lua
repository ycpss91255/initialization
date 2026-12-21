-- Comment.nvim falls back to a treesitter lookup that raises an error for
-- filetypes without a parser (sshconfig, conf, ...), which shows up as
-- "[Comment.nvim] nil" and aborts the toggle. Never let the hook fail: use the
-- treesitter-aware commentstring when available, else the buffer's own.
local ts_hook = require("ts_context_commentstring.integrations.comment_nvim").create_pre_hook()

return {
	pre_hook = function(ctx)
		local ok, cstr = pcall(ts_hook, ctx)
		if ok and cstr then
			return cstr
		end
		return vim.bo.commentstring
	end,
}
