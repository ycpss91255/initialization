# tide keeps one universal variable per shell (_tide_prompt_<pid>) and only erases it when the shell
# exits normally. Shells killed by a WSL shutdown or herdr restart leave theirs behind; thousands of
# them made fish_variables 3 MB, and every prompt rewrites that file (prompt 200 ms, startup 1.3 s).
# Drop the entries of shells that no longer exist.
if status is-interactive
    for v in (set -U --names | string match -r '^_tide_prompt_\d+$')
        test -d /proc/(string replace _tide_prompt_ '' $v); or set -e -U $v
    end
end
