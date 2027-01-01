local editor = {}

-- Upstream loads Comment.nvim on CursorHold, which never fires while a visual
-- selection is active (or right after startup), so `gc` / `gb` silently did
-- nothing until the cursor had idled in normal mode. Load it with the buffer.
editor["numToStr/Comment.nvim"] = {
	event = { "BufReadPost", "BufNewFile" },
}

-- WakaTime time tracking (also the trigger for AI activity sync on edits).
editor["wakatime/vim-wakatime"] = {
	lazy = false,
}

return editor
