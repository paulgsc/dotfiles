" Notes on code opened from a reading.
"   \n            on a line, or on selected lines: opens a small window to write in
"   :x            keeps the note         :q!  drops it
"   :Notes        shows every note; gF on a note's first line goes back to the code
"   :NotesCopy    copies the notes not copied before; :NotesCopy! copies all of them
" Kept in ~/readings/notes.md, a plain file that is only ever added to from here. While a note
" is being written, a draft of it is on disk too: if its window dies, the next file opened
" from a reading puts that draft among the notes.
let s:kept = expand('~/.cache/readings/')
let s:notes = expand('~/readings/notes.md')
let s:drafts = expand('~/readings/drafts/')

function! s:Append(lines) abort
  call mkdir(fnamemodify(s:notes, ':h'), 'p', 0700)
  let l:ok = writefile(a:lines, s:notes, 'as') == 0
  silent! checktime
  return l:ok
endfunction

function! s:Note(first, last) abort
  let l:file = expand('%:p')
  if stridx(l:file, s:kept) != 0
    echo 'Not a file opened from a reading'
    return
  endif
  let l:lines = a:first == a:last ? a:first : a:first . '-' . a:last
  let l:head = ['## ' . l:file[len(s:kept):] . ':' . l:lines]
        \ + map(getline(a:first, min([a:last, a:first + 9])), '"> " . v:val') + ['']
  botright 6new
  setlocal buftype=acwrite bufhidden=wipe noswapfile filetype=markdown wrap linebreak
  silent execute 'file' fnameescape('note on line ' . l:lines . ' #' . bufnr(''))
  let b:head = l:head
  let b:draft = s:drafts . getpid() . '-' . bufnr('') . '.md'
  autocmd TextChanged,TextChangedI,TextChangedP <buffer> call s:Draft()
  autocmd BufWriteCmd <buffer> call s:Keep()
  autocmd BufWipeout <buffer> call delete(getbufvar(str2nr(expand('<abuf>')), 'draft'))
  " Leaving Vim drops it too, unless Vim is being killed.
  autocmd VimLeavePre * if !v:dying | call s:DropDrafts() | endif
  startinsert
endfunction

function! s:DropDrafts() abort
  for l:draft in glob(s:drafts . getpid() . '-*.md', 1, 1)
    call delete(l:draft)
  endfor
endfunction

function! s:Draft() abort
  if join(getline(1, '$')) =~# '\S'
    call mkdir(s:drafts, 'p', 0700)
    call writefile(b:head + getline(1, '$') + [''], b:draft)
  endif
endfunction

" Appends, so notes written in several windows never overwrite each other.
function! s:Keep() abort
  " Kept already, and unchanged since: :wq writes again after a :w.
  if !&modifiable
    return
  endif
  let l:text = getline(1, '$')
  if join(l:text) =~# '\S'
    if !s:Append(b:head + l:text + [''])
      echoerr 'The note was not kept'
      return
    endif
    setlocal nomodifiable
  endif
  setlocal nomodified
  call delete(b:draft)
endfunction

" A draft whose Vim is gone becomes a note. Renaming first lets only one Vim take it. This runs
" before any note is written here, so a draft with this Vim's own number is an older Vim's.
function! s:Recover() abort
  " One named X.md.PID was taken by a Vim that may have died before it was done: that PID says.
  for l:draft in glob(s:drafts . '*.md', 1, 1) + glob(s:drafts . '*.md.[0-9]*', 1, 1)
    let l:pid = matchstr(l:draft, l:draft =~# '\.md$' ? '[^/]\{-}\zs\d\+\ze-\d\+\.md$' : '\d\+$')
    let l:runs = '/proc/' . l:pid . '/cmdline'
    if l:pid != getpid() && filereadable(l:runs) && join(readfile(l:runs)) =~# 'vim'
      continue
    endif
    let l:mine = substitute(l:draft, '\.md\.\d\+$', '.md', '') . '.' . getpid()
    if rename(l:draft, l:mine) != 0
      continue
    endif
    let l:kept = 0
    try
      let l:kept = s:Append(readfile(l:mine))
    catch
    endtry
    if l:kept
      call delete(l:mine)
    else
      call rename(l:mine, l:draft)
    endif
  endfor
endfunction

function! s:Copy(all) abort
  let l:lines = filereadable(s:notes) ? readfile(s:notes) : []
  let l:last = a:all ? -1 : len(l:lines) - 1
  while l:last >= 0 && l:lines[l:last] !~# '^<!-- copied .* -->$'
    let l:last -= 1
  endwhile
  let l:new = filter(l:lines[l:last + 1 :], 'v:val !~# "^<!-- copied .* -->$"')
  let l:count = len(filter(copy(l:new), 'v:val =~# "^## "'))
  if join(l:new) !~# '\S'
    echo a:all ? 'No notes yet' : 'Nothing new. :NotesCopy! copies every note again'
    return
  endif
  let l:out = tempname()
  call writefile(l:new, l:out)
  silent execute '!wclip <' . shellescape(l:out, 1)
  let l:failed = v:shell_error
  redraw!
  call delete(l:out)
  if l:failed
    echo 'Could not copy the notes'
    return
  endif
  call s:Append(['<!-- copied ' . strftime('%Y-%m-%d %H:%M') . ' -->', ''])
  echo l:count . (l:count == 1 ? ' note' : ' notes') . ' copied. :NotesCopy! copies every note again'
endfunction

nnoremap <silent> <leader>n :<C-u>call <SID>Note(line('.'), line('.'))<CR>
xnoremap <silent> <leader>n :<C-u>call <SID>Note(line("'<"), line("'>"))<CR>
" Editing the notes by hand keeps the file as it was before that edit, in notes.md.before.
function! s:Open() abort
  if !filereadable(s:notes)
    echo 'No notes yet'
    return
  endif
  execute 'botright split' fnameescape(s:notes)
  setlocal noreadonly autoread
  autocmd! BufWritePre <buffer>
  autocmd BufWritePre <buffer> call writefile(readfile(s:notes), s:notes . '.before')
endfunction

command! Notes call s:Open()
command! -bang NotesCopy call s:Copy(<bang>0)
let &path = s:kept . ',' . &path
call s:Recover()
