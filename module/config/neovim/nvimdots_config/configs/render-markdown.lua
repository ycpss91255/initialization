-- Extend the nvimdots defaults (a table is merged, not replaced): hide the HTML
-- tags and colour their content: <ins> noun underline, <mark> added, <del> replaced old text.
return {
	html = {
		tag = {
			ins = { icon = "", scope_highlight = "Underlined" },
			mark = { icon = "", scope_highlight = "DiffAdd" },
			del = { icon = "", scope_highlight = "DiffDelete" },
		},
	},
}
