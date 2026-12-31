{
  lib,
  runCommand,
  makeWrapper,
  git,
  python3,
  tinymist,
  tmux,
  typst,
  vim-custom,
}:
# reading: a Typst page whose code links open in tmux's Vim.  docs/reading.md.
# test.sh runs it against a throwaway home and tmux server; CI runs that.
runCommand "reading" {
  nativeBuildInputs = [makeWrapper];
  meta.mainProgram = "reading";
} ''
  install -Dm444 ${./reading.py} $out/share/reading/reading.py
  install -Dm444 ${./desk.py} $out/share/reading/desk.py
  mkdir -p $out/share/reading
  # A page is one file on its own, so each starts with the links' definitions.
  cat ${./kit.typ} ${./template.typ} > $out/share/reading/template.typ
  cat ${./kit.typ} ${./week.typ} > $out/share/reading/week.typ
  install -Dm444 ${./note.vim} $out/share/reading/note.vim
  cat ${./kit.typ} ${./practice.typ} > $out/share/reading/practice.typ
  # tmux comes last on the PATH: the client has to match the server already running.
  makeWrapper ${lib.getExe python3} $out/bin/reading \
    --add-flags "-I -B $out/share/reading/reading.py" \
    --set READING_SELF $out/bin/reading \
    --prefix PATH : ${lib.makeBinPath [git tinymist typst vim-custom]} \
    --suffix PATH : ${lib.makeBinPath [tmux]}
''
