local bind = require("keymap.bind")
local map_cr = bind.map_cr
local map_cu = bind.map_cu
local map_cmd = bind.map_cmd
local map_callback = bind.map_callback
local et = bind.escape_termcode

return {
	-- Upstream maps these to <Plug> targets with :with_noremap(), and a
	-- noremap mapping cannot resolve <Plug>, so `gc` / `gb` did nothing.
	["n|gc"] = map_cmd("<Plug>(comment_toggle_linewise)"):with_silent():with_desc("edit: Toggle comment for line with operator"),
	["n|gb"] = map_cmd("<Plug>(comment_toggle_blockwise)"):with_silent():with_desc("edit: Toggle comment for block with operator"),
	["x|gc"] = map_cmd("<Plug>(comment_toggle_linewise_visual)"):with_silent():with_desc("edit: Toggle comment for line with selection"),
	["x|gb"] = map_cmd("<Plug>(comment_toggle_blockwise_visual)"):with_silent():with_desc("edit: Toggle comment for block with selection"),
    -- ["n|<C-/>"] = map_callback(function()
    --         return vim.v.count == 0 and et("<Plug>(comment_toggle_linewise_current)")
    --             or et("<Plug>(comment_toggle_linewise_count)")
    --     end)
    --     :with_silent()
    --     :with_noremap()
    --     :with_expr()
    --     :with_desc("edit: Toggle comment for line"),
}
