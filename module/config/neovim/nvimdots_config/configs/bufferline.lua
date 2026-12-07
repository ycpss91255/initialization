return function(opts)
	opts.options.mode = "tabs"
	opts.options.show_tab_indicators = nil
	opts.options.close_command = nil
	opts.options.right_mouse_command = nil
	opts.options.custom_filter = function(buf)
		return vim.bo[buf].filetype ~= "NvimTree"
	end
	opts.options.name_formatter = function(buf)
		if vim.fn.isdirectory(buf.path) == 1 then
			return vim.fn.fnamemodify(buf.path:gsub("/+$", ""), ":t") .. "/"
		end
	end
	return opts
end
