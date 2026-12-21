vim.g.editorconfig = 0
vim.g.netrw_browse_split = 3 -- Open files in a new tab from netrw

-- WSL: pin the clipboard provider to xclip (WSLg syncs it with Windows).
-- Auto-detection prefers win32yank.exe and errors E475 when it is not usable.
if vim.fn.has("wsl") == 1 and vim.fn.executable("xclip") == 1 then
	vim.g.clipboard = {
		name = "xclip-wsl",
		copy = { ["+"] = "xclip -selection clipboard -in", ["*"] = "xclip -selection primary -in" },
		paste = { ["+"] = "xclip -selection clipboard -out", ["*"] = "xclip -selection primary -out" },
		cache_enabled = 0,
	}
end

local options = {
    autochdir = true, -- Change working directory to the file's directory
    cmdheight = 2, -- Height of the command line area
    cmdwinheight = 10, -- Height of the command window when opened
    colorcolumn = '80,120', -- Highlight columns at these character counts to help maintain line length
    completeopt = 'menu,menuone,noselect', -- Options for code completion menu
    conceallevel = 0, -- Do not hide text (e.g., in markdown or LaTeX files)
    expandtab = true, -- Expand tabs to spaces
    foldmethod = 'indent', -- Use indentation level for folding
    hlsearch = true, -- Highlight search matches
    tabstop = 2, -- Number of spaces that a <Tab> in the file counts for highlighting
    textwidth = 120, -- Set the maximum number of characters for automatic line break
    scrolloff = 10, -- Keep 15 lines visible when scrolling
    shiftwidth = 2, -- Number of spaces to use for each step of (auto)indent
    showmatch = true, -- When a bracket is inserted, briefly jump to the matching one
    smartindent = true, -- Enable smart indentation
    softtabstop = 2, -- Number of spaces that a <Tab> counts for while editing
    wrap = true, -- Wrap lines
    wrapmargin = 2, -- Margin for line wrapping
}

return options
