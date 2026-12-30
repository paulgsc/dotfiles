" Folding by brackets: on a line that opens a block, `za` closes the block and opens it
" again. zM closes every block, zR opens them all. Files start with everything open.
"
" Vim's default foldmethod is manual, which has no folds until zf makes one, so `za` said
" E490. The two ready-made methods don't put a fold on every bracket line: 'indent' starts
" one line too late, and 'syntax' depends on the language file (it finds 16 of 22 in a
" some-ui .ts, and none in Nix). So this counts (), [] and {}.
"
" It counts when a fold key is pressed, and only if the text has changed since the last
" time. The method goes back to manual at once, which keeps the folds, so typing, saving and
" undo never wait for it. Making folds again drops any made by hand with zf in that window.

" The fold value of each line, from the last count.
def g:BracketFold(lnum: number): string
  return get(b:bracket_folds, lnum - 1, '=')
enddef

" Makes the folds if they're missing or out of date, then gives the key back.
def g:BracketFoldKey(key: string): string
  # Only where nothing else has chosen a method: a diff, or a file type with its own.
  if &foldmethod !=# 'manual' || &buftype !=# '' || line('$') > 20000
    return key
  endif
  if get(w:, 'bracket_folds_of', []) == [bufnr(), b:changedtick]
    return key
  endif
  if get(w:, 'bracket_folds_of', [0])[0] != bufnr()
    # The first time here. Folds that are already there came along from another window, or
    # are someone's own.
    if range(1, line('$'))->indexof((_, lnum) => foldlevel(lnum) > 0) < 0
      setlocal foldlevel=99
    elseif !get(b:, 'bracket_folds_made', false)
      return key
    endif
  endif
  b:bracket_folds = s:Levels()
  b:bracket_folds_made = true
  const expr = &l:foldexpr
  setlocal foldexpr=g:BracketFold(v:lnum) foldmethod=expr
  foldlevel(1)  # makes Vim work the folds out now
  setlocal foldmethod=manual
  &l:foldexpr = expr
  w:bracket_folds_of = [bufnr(), b:changedtick]
  return key
enddef

def s:Levels(): list<string>
  const pair = {')': '(', ']': '[', '}': '{'}
  # Brackets in a comment line, a string or a trailing comment aren't blocks. A quote opens
  # a string only if it closes on the line, which leaves Rust's lifetimes alone.
  const hash = index(['nix', 'python', 'sh', 'bash', 'yaml', 'toml', 'conf', 'make'], &filetype) >= 0
  const comment = hash ? '^\s*#' : '^\s*\%(//\|/\*\|\*\s\|\*/\|\*$\)'
  const noise = '"\%(\\.\|[^"\\]\)*"\|''\%(\\.\|[^''\\ ]\)*''' .. (hash ? '\|\s#.*$' : '\|\s//.*$')
  # Nor are those in a JavaScript regex: a slash where a value starts, up to the next one.
  const regex = &filetype =~ '^\%(java\|type\)script' ? '\%(^\|[=(,:!&|?{};]\)\s*\zs/[*/]\@!\%(\\.\|\[\%(\\.\|[^]\\]\)*\]\|[^/\\[]\)\+/' : ''
  var levels: list<string> = []
  # The brackets still open: each one's kind, line, and how many lines have one open by then.
  var open: list<string> = []
  var from: list<number> = []
  var deep: list<number> = []
  var lnum = 0
  for text in getline(1, '$')
    lnum += 1
    const before = empty(deep) ? 0 : deep[-1]
    if text !~ '[][(){}]' || text =~ comment
      levels->add(string(before))
      continue
    endif
    const code = regex == '' || text !~ '/' ? text : text->substitute(regex, '', 'g')
    for char in code->substitute(noise, '', 'g')->substitute('[^][(){}]', '', 'g')->split('\zs')
      if !pair->has_key(char)
        # Brackets opened on one line are one fold: `f({` and its `})`.
        const now = empty(deep) ? 0 : deep[-1]
        deep->add(!empty(from) && from[-1] == lnum ? now : now + 1)
        open->add(char)
        from->add(lnum)
        continue
      endif
      # Its opener is normally the last one. A stray closer looks back a little, then is ignored.
      var at = len(open) - 1
      const stop = max([at - 50, 0])
      while at >= stop && open[at] != pair[char]
        at -= 1
      endwhile
      if at >= stop && at >= 0
        open->remove(at, -1)
        from->remove(at, -1)
        deep->remove(at, -1)
      endif
    endfor
    const after = empty(deep) ? 0 : deep[-1]
    levels->add(!empty(from) && from[-1] == lnum ? '>' .. after : string(max([before, after])))
  endfor
  return levels
enddef

for s:key in ['za', 'zA', 'zc', 'zC', 'zo', 'zO', 'zm', 'zM', 'zr', 'zR', 'zj', 'zk', '[z', ']z']
  execute 'nnoremap <expr>' s:key 'g:BracketFoldKey(' .. string(s:key) .. ')'
  execute 'xnoremap <expr>' s:key 'g:BracketFoldKey(' .. string(s:key) .. ')'
endfor
unlet s:key
