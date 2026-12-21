# zsh module guide

`setup_ubuntu install zsh` installs zsh next to fish (fish stays the
recommended interactive shell; no `chsh` unless `INIT_UBUNTU_ZSH_CHSH=1`).
The config lives in `~/.config/zsh/` (payload: `module/config/zsh/`) and
`~/.zshrc` only gets one marker line that sources it.

Minimal stack, no oh-my-zsh: zsh + starship + zsh-autosuggestions +
zsh-syntax-highlighting + zsh-completions.

## Key bindings (fzf.fish parity)

Same set as the fish config's fzf.fish defaults, written as small zle widgets
(`functions/fzf-search-*`, bound in `conf.d/65-fzf.zsh`); they only need `fzf`.

| Key | Action | Inserts |
|---|---|---|
| Ctrl-Alt-F | search files/dirs (fd, or find) under the cwd, or under the directory named by the current token | the selection, replacing the current token |
| Ctrl-Alt-L | git log, preview `git show` | full commit hashes |
| Ctrl-Alt-S | git status, preview diff | changed paths |
| Ctrl-R | history (multi-line commands kept) | the selection, replacing the whole line |
| Ctrl-Alt-P | processes | pids |
| Ctrl-V | shell variables, preview value/type; `$HO` + Ctrl-V gives `$HOME` | names |

**Removed / changed compared with a stock zsh + fzf setup** (this is what fish
does too):

- **Ctrl-T, Alt-C and `**<Tab>` completion are not bound.** They come from
  `fzf --zsh`, which this config no longer loads; fzf.fish has no such
  bindings. Use Ctrl-Alt-F instead of Ctrl-T, and `z`/zoxide instead of Alt-C.
  To get them back, add `source <(fzf --zsh)` (fzf >= 0.48) to your own
  `~/.zshrc` after the marker line; it will override Ctrl-R with fzf's version.
- **Ctrl-V is no longer `quoted-insert`** (it inserted the next key literally; add
  `bindkey '^[^V' quoted-insert` to your `~/.zshrc` if you need it). Pasting is not affected: terminals paste
  through bracketed paste, not the Ctrl-V key.
- Flow control is off (`unsetopt FLOW_CONTROL`) so Ctrl-Alt-S reaches zsh;
  Ctrl-S / Ctrl-Q no longer freeze/unfreeze the terminal.

Ctrl-Alt-<letter> is sent as `ESC` + control character by xterm-style
terminals (Windows Terminal/WSL included); the CSI-u forms are bound too.

## zsh is not bash: what breaks when you paste bash

zsh runs most bash one-liners unchanged: in the zshcmp comparison of 90 paste
samples, 70 (78%) behaved exactly like bash (stdout and exit code), versus 24
(27%) for fish. The rest is where zsh deliberately differs. The common ones:

| Bash habit | In zsh | Write instead |
|---|---|---|
| `ls *.nomatch`, `curl host/x?y=1` | `zsh: no matches found` (unmatched glob is an error) | quote it (`'host/x?y=1'`), or `setopt NO_NOMATCH` |
| `[ "$a" == b ]` | `zsh: = not found` (`=cmd` expansion) | `[ "$a" = b ]` or `[[ $a == b ]]` |
| `${v^^}`, `${v,,}` | bad substitution | `${(U)v}`, `${(L)v}` |
| `${!v}` (indirect) | not supported | `${(P)v}` |
| `${arr[0]}` | arrays start at 1 (`arr[0]` is empty) | `${arr[1]}`, or `setopt KSH_ARRAYS` |
| `${PIPESTATUS[@]}` | no such variable | `$pipestatus` |
| `read -a arr`, `mapfile` | different/absent | `read -A arr`, `arr=("${(@f)$(cmd)}")` |
| `declare -A m; ${!m[@]}` | keys via a different syntax | `${(k)m}` |
| `local -n ref=x`, `shopt`, `type -t`, `BASH_REMATCH`, `$FUNCNAME` | not available / different | `${(P)x}`, `setopt`, `whence -w`, `$match`, `$funcstack` |
| `set -- $x; echo $#` | no word splitting of unquoted vars | `set -- ${=x}` |

Notes:

- `interactive_comments` is on, so pasting commands with `# comments` works.
- `EXTENDED_GLOB` is deliberately *not* global (`HEAD^` and friends would
  need quoting); the compdump freshness check enables it locally.
- Scripts are unaffected: they keep their `#!/usr/bin/env bash` shebang, and
  `bash -c '...'` from zsh is plain bash. Only what you type or paste into the
  interactive zsh prompt is parsed by zsh.
- Failed commands stay in this session's history (Up arrow) but are not
  written to `~/.zsh_history` (fish sponge parity); successful ones are written
  immediately and shared live between sessions.
