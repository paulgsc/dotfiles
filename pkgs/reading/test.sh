#!/usr/bin/env bash
# Runs `reading` in a throwaway home, with its own tmux server, ports and repositories:
#   nix build .#reading && bash pkgs/reading/test.sh result/bin/reading [SCRATCH]
# SCRATCH is a build of paulgsc/scratch, to compile and run an exercise for real. Without it a
# stand-in that only opens Vim takes its place. Needs curl, git and tmux. Nothing outside the temporary directory is touched.
set -euo pipefail

reading=$(readlink -f "$1")
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/reading-test.XXXXXX")
export HOME=$T/home TMUX_TMPDIR=$T TERM=xterm-256color
export READING_PAGE_PORT=${READING_PAGE_PORT:-3173} READING_OPENER_PORT=${READING_OPENER_PORT:-3172}
unset TMUX TMUX_PANE XDG_CACHE_HOME
page=http://localhost:$READING_PAGE_PORT opener=http://localhost:$READING_OPENER_PORT
export XDG_RUNTIME_DIR=$T/run # where scratch puts what it builds, so this counts only its own
mkdir -p "$HOME/dev" "$T/far" "$T/run"
trap 'tmux kill-server 2>/dev/null || true; sleep 0.5; rm -rf "$T"' EXIT

ok() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; [ ! -f "$T/said" ] || sed 's/^/      | /' "$T/said"; exit 1; }
same() { [ "$2" = "$3" ] && ok "$1" || fail "$1: expected [$2], got [$3]"; }
hasnt() { grep -qF -- "$2" <<<"$3" && fail "$1: [$2] in [$3]" || ok "$1"; }
has() { grep -qF -- "$2" <<<"$3" && ok "$1" || fail "$1: no [$2] in [$3]"; }

PATH=$(tr ':' '\n' <"$reading" | grep -oE '/nix/store/[^ "]+-vim/bin' | head -1):$PATH # the scratchpad runs the Vim on the PATH
real_scratch=${2:+$(readlink -f "$2")}
printf '#!/bin/sh\n[ "$1" = keep ] && cd "$2" && vim main.rs\n' >"$T/scratch"; chmod +x "$T/scratch"
export READING_SCRATCH=${real_scratch:-$T/scratch}
[ -z "$real_scratch" ] || PATH=${real_scratch%/*}:$PATH # as its dev shell has it: it runs itself by name

python3 -B "$here/desk_test.py" "$(dirname "$(grep -oE '/nix/store/[^ "]+/reading\.py' "$reading" | head -1)")" 2>"$T/said" && ok "a log becomes the right stretches" || fail "desk.py"
# Home, or nothing where home would be until it is started.
home_port=$((READING_PAGE_PORT + 1000)); export READING_HOME_API=http://127.0.0.1:$home_port/api/v1
mkdir "$T/home-is"; echo up >"$T/home-is/mode"; cp "$here/week-sample.json" "$T/home-is/week"

# Two repositories "on GitHub", and checkouts that are one commit behind.
export GIT_CONFIG_GLOBAL=$T/gitconfig
git config --global user.name t; git config --global user.email t@t; git config --global init.defaultBranch main
git config --global uploadpack.allowAnySHA1InWant true
git config --global "url.file://$T/far/.insteadOf" https://github.com/paulgsc/
for repo in some-ui server; do
  git init -q "$T/far/$repo.git"
  (cd "$T/far/$repo.git" && mkdir src && seq 1 60 >src/a.ts && git add . && git commit -qm one)
  git clone -q "$T/far/$repo.git" "$HOME/dev/$repo"
  (cd "$T/far/$repo.git" && echo "// vim: set tw=7 :" >>src/a.ts && ln -s a.ts src/link.ts && echo id >'src/[id]+.ts' && git add . && git commit -qm two)
done
at=$(git -C "$T/far/some-ui.git" rev-parse HEAD)
main=$(git -C "$HOME/dev/some-ui" rev-parse HEAD)

# The person's own session, with a window of theirs that must survive everything.
tmux -f /dev/null new-session -d -s mine -x 120 -y 40 -n shell "bash --norc"
tmux new-window -d -t mine: -n theirs "sleep 1000"
shell=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="shell"{print $1}')
say() { # run `reading ...` in the person's pane, wait for it, keep what it printed
  rm -f "$T/done"
  tmux send-keys -t "$shell" "$reading $* >$T/said 2>&1; echo \$? >$T/done" Enter
  for _ in $(seq 1 600); do [ -s "$T/done" ] && return 0; sleep 0.1; done
  fail "reading $* didn't finish in a minute"
}
windows() { tmux list-windows -t mine: -F '#{window_name}' | sort | paste -sd' '; }
left_are() { for _ in $(seq 1 100); do [ "$(windows)" = "$1" ] && return 0; sleep 0.1; done; return 0; } # an exercise's second pane goes a moment after its first
made() { (cd "$HOME/readings" && ls -d -- */ | tr -d / | grep -v '^drafts$' | paste -sd' '); }
wait_window() { for _ in $(seq 1 50); do windows | grep -qw -- "$1" && return 0; sleep 0.1; done; fail "window $1 never came: $(windows)"; }
key() { tr '\0' '\n' <"/proc/$(pgrep -f "data-plane-host 127.0.0.1:$READING_PAGE_PORT" | head -1)/cmdline" | sed -n 's/^key=//p'; }
until_ok() { for _ in $(seq 1 100); do "$@" 2>/dev/null && return 0; sleep 0.1; done; tmux capture-pane -p -t "$vim" | sed '/^~\? *$/d' | tail -8; fail "waited 10 seconds for: $*, on the screen above"; }
shows() { grep -q -- "$1" <<<"$(tmux capture-pane -p -t "$vim")"; } # what the Vim under test has on screen
ready() { shows NORMAL || { ! shows "Press ENTER" || tmux send-keys -t "$vim" Enter; false; }; } # a new home's first Vim says it made the theme's files
click() { curl -s -m 20 -o "$T/body" -w '%{http_code}' "$opener/open?key=$1&repo=$2&at=$3&file=$4&line=$5"; }

say; has "with none, says how to make one" "No readings yet" "$(cat "$T/said")"

say first; same "a new reading opens" 0 "$(cat "$T/done")"
same "it says where the page is, on a line of its own" "$page/" "$(tail -1 "$T/said")"
same "its two windows are beside theirs" "first first-page shell theirs" "$(windows)"
same "the person stays in the pane with the link" shell "$(tmux display-message -p -t mine: '#W')"
same "the page answers" 200 "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$page/")"
listening=$(cat /proc/net/tcp | awk '$4=="0A"{print $2}')
for port in $READING_PAGE_PORT $READING_OPENER_PORT; do
  same "port $port listens on 127.0.0.1 alone" "0100007F:$(printf %04X "$port")" "$(grep ":$(printf %04X "$port")\$" <<<"$listening")"
done
# A new home's first Vim writes the theme's files, and one closed halfway spoils the next.
vim=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="first"{print $1}'); until_ok ready
one=$(key); same "the key is 32 hex digits" 1 "$(grep -cE '^[0-9a-f]{32}$' <<<"$one")"
! grep -rqF -- "$one" "$HOME" "$T/said" && ok "the key is in no file and not on screen" || fail "the key was written down"
! tmux capture-pane -p -S - -t mine:first-page | grep -qF -- "$one" && ok "nor in the page's window" || fail "the key is in the page's window"
say; has "the list marks it open" "first  (open)" "$(cat "$T/said")"

# Existing content is kept, and its versions are fetched before anyone clicks.
source=$HOME/readings/first/reading.typ
cat >>"$source" <<TYP
#code("some-ui", "$at", "src/a.ts", 42)
TYP
sum=$(sha256sum <"$source")
! git -C "$HOME/dev/some-ui" cat-file -e "$at" 2>/dev/null && ok "that version isn't here yet" || fail "test setup"
say first; same "a second run works" 0 "$(cat "$T/done")"
same "and leaves no old windows" "first first-page shell theirs" "$(windows)"
same "the reading is untouched" "$sum" "$(sha256sum <"$source")"
git -C "$HOME/dev/some-ui" cat-file -e "$at" && ok "the linked version was fetched at the start" || fail "not fetched"
same "no branch moved" "$main" "$(git -C "$HOME/dev/some-ui" rev-parse HEAD origin/main | uniq)"
two=$(key); [ "$one" != "$two" ] && ok "with a fresh key" || fail "same key twice"

exec 9<>"/dev/tcp/127.0.0.1/$READING_OPENER_PORT" # an idle connection, as Firefox opens
same "a click works beside an idle connection" 200 "$(click "$two" some-ui "$at" src/a.ts 42)"
exec 9>&-
has "and its tab closes itself" "close()" "$(cat "$T/body")"
wait_window a.ts
vim=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="a.ts"{print $1}')
until_ok ready
tmux send-keys -t "$vim" ":call writefile([line('.').' '.&readonly.' '.&modeline.' '.&textwidth], '$T/vim')" Enter
until_ok test -s "$T/vim"
same "line, read-only, modelines off, and the file's modeline ignored" "42 1 0 0" "$(cat "$T/vim")"

same "the old key is refused" 403 "$(click "$one" some-ui "$at" src/a.ts 42)"
same "another repository is refused" 403 "$(click "$two" dotfiles "$at" src/a.ts 42)"
same "a short commit is refused" 403 "$(click "$two" some-ui "${at:0:12}" src/a.ts 42)"
same "a branch name is refused" 403 "$(click "$two" some-ui main src/a.ts 42)"
same "climbing out is refused" 403 "$(click "$two" some-ui "$at" ../a.ts 42)"
same "an absolute path is refused" 403 "$(click "$two" some-ui "$at" /etc/passwd 1)"
same "an option as a path is refused" 403 "$(click "$two" some-ui "$at" -c 1)"
same "a command as a line is refused" 403 "$(click "$two" some-ui "$at" src/a.ts '1|q')"
same "a folder is not a file" 404 "$(click "$two" some-ui "$at" src 1)"
same "a symlink isn't followed or shown" 404 "$(click "$two" some-ui "$at" src/link.ts 1)"
same "a name with brackets and a plus opens" 200 "$(click "$two" some-ui "$at" 'src/%5Bid%5D%2B.ts' 1)"
same "an unknown version is a plain 404" 404 "$(click "$two" some-ui "$(printf '0%.0s' {1..40})" src/a.ts 1)"
same "another host name gets nothing" 404 "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: evil.example' "$opener/open?key=$two&repo=some-ui&at=$at&file=src/a.ts&line=1")"

# Clicks share one Vim: the bracket file above took a.ts's window, and so on.
codes() { tmux list-panes -a -F '#{pane_id} #{@reading-code}' | awk '$2==1{print $1}' | paste -sd' '; }
same "a second file took the first one's window" "$vim" "$(codes)"
same "and its name" "[id]+.ts first first-page shell theirs" "$(windows)"
for line in 1 2 3 4 5; do click "$two" some-ui "$at" src/a.ts $line >"$T/c$line" & done; wait $(jobs -p)
same "five clicks at once all open" "200 200 200 200 200" "$(cat "$T"/c[1-5] | sed 's/200/200 /g;s/ $//')"
same "in one Vim" "$vim" "$(codes)"
tmux select-window -t mine:shell
same "a click from another window" 200 "$(click "$two" some-ui "$at" src/a.ts 42)"
same "brings that one to the front" a.ts "$(tmux display-message -p -t mine: '#W')"
same "in one Vim still" "$vim" "$(codes)"
tmux new-session -d -t mine -s view; tmux select-window -t view:theirs; tmux select-window -t mine:shell
same "a click with two views of the windows" 200 "$(click "$two" some-ui "$at" src/a.ts 42)"
same "shows it in the one reading runs in" "a.ts theirs" "$(tmux display-message -p -t mine: '#W') $(tmux display-message -p -t view: '#W')"
tmux kill-session -t view
tmux split-window -d -t "$vim" "sleep 1000"; tmux rename-window -t "$vim" work
same "a click with my own pane beside it" 200 "$(click "$two" some-ui "$at" src/a.ts 42)"
same "keeps my name for the window" work "$(tmux display-message -p -t "$vim" '#W')"
tmux kill-pane -a -t "$vim"; same "alone again" 200 "$(click "$two" some-ui "$at" src/a.ts 42)"
same "it is named for the file" a.ts "$(tmux display-message -p -t "$vim" '#W')"
# A slow click, whose version has to be fetched, doesn't replace a later one.
(cd "$T/far/some-ui.git" && echo late >src/late.ts && git add . && git commit -qm three)
printf '#!/bin/sh\nsleep 3\nexec git-upload-pack "$@"\n' >"$T/slow"; chmod +x "$T/slow"
git config --global "url.ext::$T/slow $T/far/.insteadOf" https://github.com/paulgsc/; git config --global protocol.ext.allow always
git config --global --unset "url.file://$T/far/.insteadOf"
click "$two" some-ui "$(git -C "$T/far/some-ui.git" rev-parse HEAD)" src/late.ts 1 >"$T/late" & slow=$!; sleep 1
same "a click while an earlier one is still fetching" 200 "$(click "$two" some-ui "$at" src/a.ts 42)"
wait $slow; same "the earlier one says so instead of replacing it" "409 a.ts" "$(cat "$T/late") $(tmux display-message -p -t "$vim" '#W')"
git config --global --unset "url.ext::$T/slow $T/far/.insteadOf"; git config --global "url.file://$T/far/.insteadOf" https://github.com/paulgsc/
until_ok ready

# Notes: \n on a line, :x keeps it, and gF on its path goes back.
notes=$HOME/readings/notes.md
tmux send-keys -t "$vim" '\' n; until_ok shows INSERT
tmux send-keys -t "$vim" "practice"; until_ok grep -rq practice "$HOME/readings/drafts"
same "a click while a note is being written" 200 "$(click "$two" some-ui "$at" src/a.ts 7)"
same "leaves it alone and opens beside it" 2 "$(codes | wc -w)"
same "the next click uses that one" 200 "$(click "$two" some-ui "$at" src/a.ts 9)"
same "so there are still two" 2 "$(codes | wc -w)"
other=$(codes | tr ' ' '\n' | grep -vx -- "$vim"); tmux kill-pane -t "$other"; until_ok shows INSERT
tmux send-keys -t "$vim" " one" Escape ":x" Enter; until_ok test -s "$notes"; sleep 0.3
same "the note names the code and quotes it" "## some-ui/$at/src/a.ts:42|> 42||practice one" "$(sed '/^$/{$d}' "$notes" | paste -sd'|')"
rm "$T/vim"; tmux send-keys -t "$vim" ":Notes" Enter; until_ok shows notes.md
tmux send-keys -t "$vim" "ggwww" "gF"; sleep 0.5
tmux send-keys -t "$vim" ":call writefile([expand('%:t').' '.line('.')], '$T/vim')" Enter
until_ok test -s "$T/vim"
same "gF on the note's path goes back to the line" "a.ts 42" "$(cat "$T/vim")"
tmux send-keys -t "$vim" ":only" Enter; sleep 0.3

# Text typed into another file in a code window counts as unsaved too.
tmux send-keys -t "$vim" ":Notes" Enter; until_ok shows notes.md
tmux send-keys -t "$vim" "Gothought of later"; until_ok shows "thought of later"; sleep 0.5
same "a click while the notes have unsaved text" 200 "$(click "$two" some-ui "$at" src/a.ts 7)"
until_ok shows "thought of later"; same "leaves them open too" 2 "$(codes | wc -w)"
tmux kill-pane -t "$(codes | tr ' ' '\n' | grep -vx -- "$vim")"
say stop; same "stop refuses while the notes have unsaved text" 1 "$(cat "$T/done")"
has "and names them" "notes.md" "$(cat "$T/said")"
tmux send-keys -t "$vim" Escape ":q!" Enter; sleep 0.5
tmux send-keys -t "$vim" '\' n; until_ok shows INSERT
tmux send-keys -t "$vim" "cut off"; until_ok grep -rq "cut off" "$HOME/readings/drafts" # and the next reading closes this window

# Another reading takes over; code windows of the old one go with it.
say second-one; same "another reading replaces it" "second-one second-one-page shell theirs" "$(windows)"

echo "half taken" >"$HOME/readings/drafts/1234567-9.md.7654321" # by a Vim that died doing it
same "a click there works too" 200 "$(click "$(key)" some-ui "$at" src/a.ts 7)"
until_ok grep -q "cut off" "$notes"
until_ok grep -q "half taken" "$notes"; ok "and one a dead Vim had taken but not kept"
same "the note cut off by the switch was kept" 1 "$(grep -c '^cut off$' "$notes")"

# :w and then :wq is one note.
vim=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="a.ts"{print $1}'); until_ok ready
tmux send-keys -t "$vim" '\' n; until_ok shows INSERT
tmux send-keys -t "$vim" "said once" Escape ":w" Enter; until_ok grep -q "said once" "$notes"
tmux send-keys -t "$vim" ":wq" Enter; sleep 0.5
same "a note written twice is kept once" 1 "$(grep -c '^said once$' "$notes")"

# A note dropped by leaving Vim altogether stays dropped.
vim=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="a.ts"{print $1}'); until_ok ready
tmux send-keys -t "$vim" '\' n; until_ok shows INSERT
tmux send-keys -t "$vim" "let go"; until_ok grep -rq "let go" "$HOME/readings/drafts"
tmux send-keys -t "$vim" Escape ":qa!" Enter; sleep 1
same "the next click opens again" 200 "$(click "$(key)" some-ui "$at" src/a.ts 7)"
wait_window a.ts; vim=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="a.ts"{print $1}'); until_ok ready; sleep 0.5
same "a note dropped with :qa! doesn't come back" "" "$(grep -rl "let go" "$notes" "$HOME/readings/drafts" || true)"

# Unsaved work stops everything, until it is saved.
sleep 1
vim=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="second-one"{print $1}')
until_ok ready
tmux send-keys -t "$vim" "Gohalf a thought"; until_ok shows "half a thought"; sleep 0.5
say stop; same "stop refuses while Vim has unsaved text" 1 "$(cat "$T/done")"
has "and names the file" "second-one/reading.typ" "$(cat "$T/said")"
say first; same "so does opening another" "a.ts second-one second-one-page shell theirs" "$(windows)"
tmux send-keys -t "$vim" Escape ":w" Enter; sleep 0.7
say stop; same "saved, stop closes its own windows and no others" "shell theirs" "$(windows)"
has "the text was kept" "half a thought" "$(cat "$HOME/readings/second-one/reading.typ")"
! pgrep -f "data-plane-host 127.0.0.1:$READING_PAGE_PORT" >/dev/null && ok "no page is left running" || fail "tinymist survived"
say stop; same "stop with nothing open is fine" "0 Nothing was open." "$(cat "$T/done" "$T/said" | paste -sd' ')"

# A code window that dies with unsaved notes: the next reading says how to get them back.
say first; hasnt "nothing is said about notes while none are lost" "vim -r" "$(cat "$T/said")"
same "a click for the notes" 200 "$(click "$(key)" some-ui "$at" src/a.ts 7)"
vim=$(tmux list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="a.ts"{print $1}'); until_ok ready
tmux send-keys -t "$vim" ":Notes" Enter; until_ok shows notes.md
tmux send-keys -t "$vim" "Gonearly lost" Escape; until_ok shows "nearly lost"; sleep 0.5
tmux kill-pane -t "$vim"; sleep 1
say first; has "notes a dead window left are said" "vim -r ~/readings/.notes.md.swp" "$(cat "$T/said")"
same "the page is still on the last line" "$page/" "$(tail -1 "$T/said")"
"$(tr ':' '\n' <"$reading" | grep -oE '/nix/store/[^ "]+-vim/bin' | head -1)/vim" -es -r "$HOME/readings/.notes.md.swp" -c "w! $T/back" -c 'qa!' </dev/null >/dev/null 2>&1 || true
has "and that command gets them back" "nearly lost" "$(cat "$T/back")"
say stop

say practice; same "the practice page opens" "0 $page/" "$(cat "$T/done") $(tail -1 "$T/said")"
same "with its two links to code" 2 "$(typst query "$HOME/readings/practice/reading.typ" link --field dest 2>/dev/null | grep -o 'at=' | wc -l)"
say stop; same "and closes" "shell theirs" "$(windows)"
for name in ../x notes.md drafts a/b '-x' "'a b'" "'#{pid}'"; do say "$name"; same "$name is not a name" 1 "$(cat "$T/done")"; done
same "refused names make nothing" "first practice second-one" "$(made)"

# `reading get`: one page from GitHub, saved once, by a command that may be pasted again.
far=$T/far/dotfiles.git; git init -q "$far"
page_of() { printf '#link("http://localhost:3142/open?key=k&repo=server&at=%s&file=src/a.ts&line=3")[a]\n= %s\n' "$(printf 'a%.0s' {1..40})" "$1"; }
(cd "$far" && mkdir readings && page_of one >readings/p.typ && ln -s p.typ readings/link.typ && echo no >readings/p.txt && git add . && git commit -qm one)
v1=$(git -C "$far" rev-parse HEAD)
(cd "$far" && page_of two >readings/p.typ && git commit -qam two); v2=$(git -C "$far" rev-parse HEAD)
(cd "$far" && git checkout -q -b fork && page_of theirs >readings/p.typ && git commit -qam theirs); theirs=$(git -C "$far" rev-parse HEAD)
git -C "$far" checkout -q main
state() { git -C "$HOME/dev/server" show-ref; git -C "$HOME/dev/server" status --short; ls -A "$HOME/dev/server/.git"; cat "$HOME/dev/server/.git/FETCH_HEAD" 2>/dev/null || true; }
get() { rc=0; (unset TMUX TMUX_PANE; "$reading" get "$@") >"$T/said" 2>&1 || rc=$?; }
printf '#!/bin/sh\ntouch "%s/hooked"\n' "$T" >"$HOME/dev/server/.git/hooks/reference-transaction"; chmod +x "$HOME/dev/server/.git/hooks/reference-transaction"
before=$(state); panes=$(windows)
mv "$far" "$far.away"; get p "dotfiles@$v1:readings/p.typ"; same "with GitHub away, get fails" 1 $rc
has "and says so, and what to do" "couldn't reach GitHub, so nothing was saved. Run the same command again" "$(cat "$T/said")"; mv "$far.away" "$far"
get p "dotfiles@$v1:readings/p.typ"; same "get saves a page, outside tmux" "0 Saved: ~/readings/p/reading.typ" "$rc $(head -1 "$T/said")"
got=$HOME/readings/p/reading.typ
same "it is the version's own bytes" "$(page_of one | sha256sum)" "$(sha256sum <"$got")"
has "and names the command that opens it" "reading p" "$(tail -1 "$T/said")"
same "it opened nothing" "$panes" "$(windows)"
same "no branch, file or FETCH_HEAD of the checkout moved" "$before" "$(state)"
[ ! -e "$T/hooked" ] && ok "and no hook of it ran" || fail "a hook ran"; rm "$HOME/dev/server/.git/hooks/reference-transaction"
git -C "$HOME/dev/server" cat-file -e "$v1" && ok "the version is there for its links" || fail "version not kept"
get p "dotfiles@$v1:readings/p.typ"; same "again, it changes nothing and says so" "0 Already there, and nothing changed: ~/readings/p/reading.typ" "$rc $(head -1 "$T/said")"
hasnt "with no difference to tell of" "same as" "$(cat "$T/said")"
(cd "$far" && page_of three >readings/p.typ && git commit -qam three); v3=$(git -C "$far" rev-parse HEAD)
echo mine >>"$got"; sum=$(sha256sum <"$got")
for v in $v2 $v3; do get p "dotfiles@$v:readings/p.typ"; same "a page I changed stays, also when another version is asked for" "0 $sum" "$rc $(sha256sum <"$got")"; done
has "and that is said" "It may not be the version you asked for" "$(cat "$T/said")"
mv "$far" "$far.away"; get p "dotfiles@$v1:readings/p.typ"; same "one that is here needs no network" "0 $sum" "$rc $(sha256sum <"$got")"; mv "$far.away" "$far"
git -C "$HOME/dev/server" gc -q --prune=now; ! git -C "$HOME/dev/server" cat-file -e "$v1" 2>/dev/null && ok "git may clear those versions away" || fail "test setup: gc"
echo "#code(\"server\", \"$v1\", \"readings/p.typ\", 1)" >"$T/link"; say linked; say stop; cat "$T/link" >>"$HOME/readings/linked/reading.typ"; say linked
hasnt "then opening a page that links to one" "server ${v1:0:10}" "$(cat "$T/said")"; git -C "$HOME/dev/server" cat-file -e "$v1" && ok "brings it again" || fail "not brought again"; say stop
for sh in bash zsh; do
  if ! command -v $sh >/dev/null; then echo "skip  no $sh here"; continue; fi
  for n in 1 2; do $sh -c "$reading get by-$sh dotfiles@$v1:readings/p.typ" >"$T/said" 2>&1 || fail "$sh, time $n"; done
  same "typed plain in $sh, twice" "$(page_of one | sha256sum)" "$(sha256sum <"$HOME/readings/by-$sh/reading.typ")"
done
for n in 1 2 3 4 5 6 7 8; do v=$v1; [ $((n % 2)) = 0 ] || v=$v2; "$reading" get race "dotfiles@$v:readings/p.typ" >"$T/race.$n" 2>&1 & done; wait $(jobs -p | tail -8) || fail "one of eight at once failed: $(cat "$T"/race.*)"
same "of eight at once, one saves" "1 7" "$(cat "$T"/race.* | grep -c ^Saved) $(cat "$T"/race.* | grep -c '^Already there')"
winner=$(grep -l ^Saved "$T"/race.*); v=one; [ $((${winner##*.} % 2)) = 0 ] || v=two
same "and its page is the one there, whole and alone" "$(page_of $v | sha256sum) reading.typ" "$(sha256sum <"$HOME/readings/race/reading.typ") $(ls -A "$HOME/readings/race")"
python3 -I -B - "$(dirname "$(grep -oE '/nix/store/[^ "]+/reading\.py' "$reading" | head -1)")" >"$T/said" 2>&1 <<'PY' && ok "a page that comes while one is fetched, or a new one is made, is never written over" || fail "a page was written over"
import pathlib, sys
sys.path.insert(0, sys.argv[1])
import reading
page = reading.READINGS / "during" / "reading.typ"
def meanwhile(*_):
    page.parent.mkdir(parents=True)
    page.write_text("first")
    return b"second"
reading.bring = meanwhile
reading.get("during", "dotfiles@" + "a" * 40 + ":p.typ")
assert page.read_text() == "first"
reading.begin(page, b"second")
assert page.read_text() == "first"
PY
has "and get says it was there" "Already there" "$(cat "$T/said")"
say blank; say stop; get blank "dotfiles@$v1:readings/p.typ"; has "over a blank page nobody touched, it says how to have this one" "rm ~/readings/blank/reading.typ" "$(cat "$T/said")"
grep -q "$v1" "$HOME/readings/blank/reading.typ" && fail "overwritten" || ok "and leaves it"
rm "$HOME/readings/blank/reading.typ"; ln -s nowhere "$HOME/readings/blank/reading.typ"; get blank "dotfiles@$v1:readings/p.typ"; same "a link to nowhere is theirs too" "0 nowhere" "$rc $(readlink "$HOME/readings/blank/reading.typ")"
has "and is said not to open" "isn't a file that can be read" "$(cat "$T/said")"
say blank; same "nor does opening it" 1 "$(cat "$T/done")"; has "which says why" "is a link to nothing" "$(cat "$T/said")"
mkdir "$HOME/readings/pipe"; mkfifo "$HOME/readings/pipe/reading.typ"; rc=0; timeout 20 "$reading" get pipe "dotfiles@$v1:readings/p.typ" >"$T/said" 2>&1 || rc=$?; same "a pipe there isn't waited for" 0 $rc; rm -r "$HOME/readings/pipe"
echo x >"$HOME/readings/file"; get file "dotfiles@$v1:readings/p.typ"; same "a file where the folder goes stops it" "1 x" "$rc $(cat "$HOME/readings/file")"; has "with what to do" "has to be a folder" "$(cat "$T/said")"; rm "$HOME/readings/file"
mv "$HOME/dev/server" "$HOME/dev/away"; get no "dotfiles@$v1:readings/p.typ"; same "with no checkout to keep versions in, it fails" 1 $rc; has "and gives the command that makes one" "git clone https://github.com/paulgsc/server.git ~/dev/server" "$(cat "$T/said")"
git init -q "$HOME/dev"; mkdir "$HOME/dev/server"; get no "dotfiles@$v1:readings/p.typ"; has "a folder inside another repository isn't one" "git can't use ~/dev/server as a checkout" "$(cat "$T/said")"; rm -rf "$HOME/dev/.git" "$HOME/dev/server"
git clone -q --depth 1 "file://$T/far/server.git" "$HOME/dev/server"; get no "server@$(git -C "$T/far/server.git" rev-parse HEAD~1):src/a.typ"; has "a checkout with half its history is said" "fetch --unshallow" "$(cat "$T/said")"
rm -rf "$HOME/dev/server"; mv "$HOME/dev/away" "$HOME/dev/server"
refused() { get "$2" "$3"; [ $rc = 1 ] && [ ! -e "$HOME/readings/no" ] && ok "refused: $1" || fail "not refused: $1"; }
refused "a commit that is only a fork's" no "dotfiles@$theirs:readings/p.typ"; has "as not on the main branch" "isn't on the main branch of dotfiles" "$(cat "$T/said")"
refused "a version that isn't there" no "dotfiles@$(printf '0%.0s' {1..40}):readings/p.typ"
refused "a file that isn't there" no "dotfiles@$v1:readings/q.typ"
refused "a symlink" no "dotfiles@$v1:readings/link.typ"
for bad in "scratch@$v1:readings/p.typ" "other/dotfiles@$v1:readings/p.typ" "dotfiles@main:readings/p.typ" "dotfiles@${v1:0:12}:readings/p.typ" "dotfiles@$v1:../p.typ" "dotfiles@$v1:readings/../p.typ" "dotfiles@$v1:/readings/p.typ" "dotfiles@$v1:-p.typ" "dotfiles@$v1:readings/p.txt" "dotfiles@$v1" "https://example.com/p.typ"; do refused "$bad" no "$bad"; done
for name in get week pair stop practice 2027-w01 ../no notes.md drafts -x; do get "$name" "dotfiles@$v1:readings/p.typ"; same "$name is not a name to save under" 1 $rc; done
! ls -d "$HOME"/readings/{get,week,pair,stop,2027-w01} >/dev/null 2>&1 && ok "and nothing was made there" || fail "a refused name made a folder"
say get; has "alone, it says how it is used" "get NAME REPOSITORY@COMMIT:PATH" "$(cat "$T/said")"
mkdir "$HOME/readings/get"; echo "= Mine" >"$HOME/readings/get/reading.typ"; say get; has "a reading of mine named get is said, not hidden" "mv ~/readings/get ~/readings/NAME" "$(cat "$T/said")"
say p; same "what was saved opens" "0 $page/" "$(cat "$T/done") $(tail -1 "$T/said")"; say stop
rm -r "$HOME"/readings/{p,by-*,race,blank,get,linked,during}

tmux new-window -d -t mine: -n squatter "exec python3 -m http.server --bind 127.0.0.1 $READING_PAGE_PORT 2>/dev/null || exec nc -l 127.0.0.1 $READING_PAGE_PORT"; sleep 1.5
if ! (exec 8<>"/dev/tcp/127.0.0.1/$READING_PAGE_PORT") 2>/dev/null; then echo "skip  no python3 or nc to hold the port"; else
  say third; same "a port someone else holds is said, not fought over" 1 "$(cat "$T/done")"
  has "by number" "port $READING_PAGE_PORT is used" "$(cat "$T/said")"
  same "and nothing was made or closed" "shell squatter theirs|first practice second-one" "$(windows)|$(made)"
fi
tmux kill-window -t mine:squatter 2>/dev/null || true; sleep 0.5

# An exercise opens in a scratchpad of its own, on a folder that is kept.
say drills; say stop
cat >>"$HOME/readings/drills/reading.typ" <<TYP
#code("some-ui", "$at", "src/a.ts", 42)
#exercise("QM-311", 1, "Say hello")[\`\`\`rust
fn main() {
    println!("hello {}", 6 * 7);
}
\`\`\`]
#exercise("QM-311", 2, "Another", "fn main() {}\\n")
TYP
same "the page's exercise links are drawn" 2 "$(typst query "$HOME/readings/drills/reading.typ" link --field dest | grep -o 'ticket=' | wc -l)"
say drills; same "a page with exercises opens" 0 "$(cat "$T/done")"
k=$(key); desk=$HOME/.local/share/rr/desk before=$HOME/.cache/rr/desk
exercise() { curl -s -m 30 -o "$T/body" -w '%{http_code}' "$opener/open?key=$1&ticket=$2&n=$3${4:-}"; }
pads() { tmux list-panes -a -F '#{pane_id} #{@reading-exercise}' | awk -v which="$1" '$2==which{print $1}' | paste -sd' '; }
same "the wrong key is refused" 403 "$(exercise "$one" QM-311 1)"
same "a ticket that isn't a key is refused" 403 "$(exercise "$k" ../QM-311 1)"
same "a number that isn't one is refused" 403 "$(exercise "$k" QM-311 1%3Bid)"
same "code in the address is refused" 403 "$(exercise "$k" QM-311 1 '&program=x')"
same "an exercise and a file at once is refused" 403 "$(exercise "$k" QM-311 1 "&repo=some-ui&at=$at&file=src/a.ts&line=1")"
same "a name given twice is refused" 403 "$(exercise "$k" QM-311 1 '&n=2')"
same "an exercise the page doesn't have is a plain 404" 404 "$(exercise "$k" QM-999 1)"
[ ! -e "$desk" ] && ok "none of those made a folder" || fail "a refused click made $(ls "$desk")"

same "a click on code first" 200 "$(click "$k" some-ui "$at" src/a.ts 42)"
wait_window a.ts; code=$(codes)
same "a click on an exercise" 200 "$(exercise "$k" QM-311 1)"
wait_window QM-311-1; vim=$(pads QM-311-1); until_ok ready
same "is in front, in a window of its own" QM-311-1 "$(tmux display-message -p -t mine: '#W')"
same "with the page's program" 'fn main() {|    println!("hello {}", 6 * 7);|}' "$(paste -sd'|' "$desk/drills-QM-311-1/main.rs")"
if [ -n "$real_scratch" ]; then
  run=$(tmux list-panes -t "$vim" -F '#{pane_id}' | grep -vx -- "$vim")
  ran() { grep -q -- "$1" <<<"$(tmux capture-pane -p -t "$run")"; }
  until_ran() { for _ in $(seq 1 300); do ran "$1" && return 0; sleep 0.1; done; tmux capture-pane -p -t "$run"; fail "the pane beside it never said: $1"; }
  until_ran "hello 42"; until_ran "exit 0"; ok "the pane beside it compiled and ran it"
fi
tmux send-keys -t "$vim" ":2s/hello/changed/" Enter ":w" Enter; until_ok grep -q changed "$desk/drills-QM-311-1/main.rs"
[ -z "$real_scratch" ] || { until_ran "changed 42"; ok "and again on a save"; }
tmux select-window -t mine:shell
same "a second click on it" 200 "$(exercise "$k" QM-311 1)"
same "shows the same window, not another" "$vim QM-311-1" "$(pads QM-311-1) $(tmux display-message -p -t mine: '#W')"
for i in 1 2 3 4 5; do exercise "$k" QM-311 2 >"$T/e$i" & done; wait $(jobs -p)
wait_window QM-311-2; same "five clicks at once open one" 1 "$(pads QM-311-2 | wc -w)"
same "a click on code" 200 "$(click "$k" some-ui "$at" src/a.ts 7)"
same "still uses the one code window" "$code" "$(codes)"
same "and leaves both exercises" "$vim 1" "$(pads QM-311-1) $(pads QM-311-2 | wc -w)"

tmux send-keys -t "$vim" "Go// not saved" Escape; until_ok shows "not saved"; sleep 0.5
same "a click while it has unsaved text" 200 "$(exercise "$k" QM-311 1)"
same "keeps it" "$vim" "$(pads QM-311-1)"
say stop; same "stop refuses while it has unsaved text" 1 "$(cat "$T/done")"
has "and names it" "drills-QM-311-1/main.rs" "$(cat "$T/said")"
tmux send-keys -t "$vim" ":w" Enter; until_ok grep -q "not saved" "$desk/drills-QM-311-1/main.rs"
say stop; left_are "shell theirs"; same "saved, stop closes it and all that came with it" "shell theirs" "$(windows)"
kept=$(sha256sum <"$desk/drills-QM-311-1/main.rs")
sleep 1; ! pgrep -f "watch $desk" >/dev/null && ok "nothing is left watching it" || fail "a watcher survived"

say drills; same "opened again" 200 "$(exercise "$(key)" QM-311 1)"
wait_window QM-311-1; vim=$(pads QM-311-1); until_ok ready
until_ok shows "changed"; ok "the work is still there, with no question asked"
same "as it was" "$kept" "$(sha256sum <"$desk/drills-QM-311-1/main.rs")"
tmux send-keys -t "$vim" ":q" Enter
for _ in $(seq 1 50); do windows | grep -qw QM-311-1 || break; sleep 0.1; done
hasnt "leaving Vim closes its window" QM-311-1 "$(windows)"
same "and keeps the folder" "$kept" "$(sha256sum <"$desk/drills-QM-311-1/main.rs")"
# A program that never ends goes with its window.
exercise "$(key)" QM-311 1 >/dev/null; wait_window QM-311-1; vim=$(pads QM-311-1); until_ok ready
if [ -n "$real_scratch" ]; then
  running() { pgrep -f "^$T/run/scratch\.[^/]*/bin\$" | wc -l || true; }
  before_run=$(running)
  echo "fn main() { std::process::Command::new(\"sleep\").arg(\"98$$\").spawn().unwrap(); loop { std::thread::sleep(std::time::Duration::from_secs(1)); } }" >"$T/forever.rs"
  tmux send-keys -t "$vim" ":%d | 0read $T/forever.rs | write" Enter; until_ok grep -q loop "$desk/drills-QM-311-1/main.rs"
  for _ in $(seq 1 400); do [ "$(running)" -gt "$before_run" ] && break; sleep 0.1; done
  same "a program that never ends is running" $((before_run + 1)) "$(running)"
  say stop; for _ in $(seq 1 100); do [ "$(running)" = "$before_run" ] && break; sleep 0.1; done
  same "stop ends it too" "$before_run" "$(running)"
  for _ in $(seq 1 30); do pgrep -f "^sleep 98$$\$" >/dev/null || break; sleep 0.1; done
  ! pgrep -f "^sleep 98$$\$" >/dev/null && ok "and what it started" || fail "its child outlived it"
  say drills; exercise "$(key)" QM-311 1 >/dev/null; wait_window QM-311-1; vim=$(pads QM-311-1); until_ok ready
fi
echo '#nosuch' >>"$HOME/readings/drills/reading.typ"
tmux select-window -t mine:shell
same "one that is open is shown even while the page has a mistake" "200 QM-311-1" "$(exercise "$(key)" QM-311 1) $(tmux display-message -p -t mine: '#W')"
tmux new-session -d -s away "sleep 1000"; tmux move-window -s mine:QM-311-1 -t away:
same "one moved to another session isn't opened twice" "409 $vim" "$(exercise "$(key)" QM-311 1) $(pads QM-311-1)"
has "and its tab says where it is" "another tmux session" "$(cat "$T/body")"
tmux kill-session -t away; sleep 0.5
same "a page with a mistake says so" 500 "$(exercise "$(key)" QM-311 1)"
has "in plain words" "the page has a mistake" "$(cat "$T/body")"
say stop

# A folder an older command left in the cache is brought over, and never over another.
rm "$HOME/readings/drills/reading.typ"; say drills; say stop
echo '#for n in range(3, 7) { exercise("QM-311", n, "Moved", "fn main() {}") }' >>"$HOME/readings/drills/reading.typ"
left() { mkdir -p "$before/drills-QM-311-$1"; echo "// $2" >"$before/drills-QM-311-$1/main.rs"; }
left 3 "worked in the cache"; left 4 older; left 5 "open now"; touch "$before/drills-QM-311-5/.main.rs.swp"
left 6 "behind a link"; mv "$before/drills-QM-311-6" "$T/elsewhere"; ln -s "$T/elsewhere" "$before/drills-QM-311-6"
mkdir -p "$desk/drills-QM-311-4"; echo "// newer" >"$desk/drills-QM-311-4/main.rs"
say drills; k=$(key)
for n in 3 4 5 6; do same "exercise $n opens" 200 "$(exercise "$k" QM-311 $n)"; done
same "work in the old place is moved" "// worked in the cache" "$(cat "$desk/drills-QM-311-3/main.rs")"
[ ! -e "$before/drills-QM-311-3" ] && ok "and not left behind" || fail "still in the cache"
same "one in both places keeps both" "// newer // older" "$(cat "$desk/drills-QM-311-4/main.rs") $(cat "$desk/drills-QM-311-4-from-cache/main.rs")"
same "one that is a link is used through it" "// behind a link" "$(cat "$T/elsewhere/main.rs")"
[ ! -e "$desk/drills-QM-311-6" ] && ok "and not copied" || fail "made another"
[ ! -e "$desk/drills-QM-311-5" ] && ok "one a Vim has open there is used where it is" || fail "moved from under a Vim"
same "and is as it was" "// open now" "$(cat "$before/drills-QM-311-5/main.rs")"
rm "$before/drills-QM-311-5/.main.rs.swp"; tmux kill-window -t mine:QM-311-5; say stop

# A scratchpad that can't open says why, in its window.
echo '#for n in (8, 9) { exercise("QM-311", n, "Fails", "fn main() {}") }' >>"$HOME/readings/drills/reading.typ"
swap() { printf '%s\n' '#!/bin/sh' "$1" >"$T/swapped"; chmod +x "$T/swapped"; }
usual=$READING_SCRATCH; tmux send-keys -t "$shell" "export READING_SCRATCH=$T/swapped" Enter
swap '[ "$1" != --help ] || { echo "scratch run FILE"; exit 0; }; echo "scratch: unknown command: $1" >&2; exit 2'
say drills; same "a click with an older scratchpad" 200 "$(exercise "$(key)" QM-311 8)"
wait_window QM-311-8; vim=$(pads QM-311-8); until_ok shows "Then click the exercise again"
until_ok shows "still has an older scratchpad"; until_ok shows "nix develop --refresh"; ok "says so, and how to take the new one"
[ -s "$desk/drills-QM-311-8/main.rs" ] && ok "the exercise's folder is there for the next click" || fail "no folder"
tmux send-keys -t "$vim" Enter
swap '[ "$1" != --help ] || { echo "scratch keep DIR"; exit 0; }; echo "no such toolchain" >&2; exit 1'
same "a click when it fails otherwise" 200 "$(exercise "$(key)" QM-311 9)"
wait_window QM-311-9; vim=$(pads QM-311-9); until_ok shows "The scratchpad didn't open."; until_ok shows "no such toolchain"
hasnt "doesn't blame its age" older "$(tmux capture-pane -p -t "$vim")"
tmux send-keys -t "$vim" Enter; tmux send-keys -t "$shell" "export READING_SCRATCH=$usual" Enter; say stop

# Rust Rounds' week, drawn from its file.
say 2026-w47; same "a week that isn't here isn't made up" 1 "$(cat "$T/done")"
has "and it says so" "isn't on this machine" "$(cat "$T/said")"
page_dir=$HOME/readings/2026-w47; mkdir -p "$page_dir"; cp "$here/week-sample.json" "$page_dir/week.json"
say 2026-w47; same "a week that is here opens" 0 "$(cat "$T/done")"
drawn() { typst compile "$page_dir/reading.typ" "$T/$1.pdf" 2>"$T/said"; }
drawn one && drawn two && same "the same week is the same page, byte for byte" "$(sha256sum <"$T/one.pdf")" "$(sha256sum <"$T/two.pdf")"
same "its Rust exercises open, and only those" "TB-101-1 TB-101-2 TB-101-3 TB-102-1 TB-103-1" "$(typst query "$page_dir/reading.typ" '<exercise>' --field value | python3 -c 'import json,sys; print(*(e["ticket"] + "-" + str(e["n"]) for e in json.load(sys.stdin)))')"
same "code in it is a code link" 2 "$(typst query "$page_dir/reading.typ" link --field dest | grep -o 'at=' | wc -l)"
same "an exercise in it opens" 200 "$(exercise "$(key)" TB-101 1)"
wait_window TB-101-1; has "on the week's own folder" "struct Foo" "$(cat "$desk/2026-w47-TB-101-1/main.rs")"
say stop
# Its words are words: Typst in them is shown, never run.
python3 - "$here/week-sample.json" "$page_dir/week.json" <<'PY'
import json, sys
week = json.load(open(sys.argv[1]))
WORDS = '#panic("ran") *b* _i_ $x$ <key> @key = H \\ `#panic("tick")` // c'
def swap(it, name=""):
    if isinstance(it, dict): return {k: swap(v, k) for k, v in it.items()}
    if isinstance(it, list): return [swap(v, name) for v in it]
    kept = {"schema", "opens", "due", "language", "kind", "outcome", "url", "repo", "commit", "path", "base", "code"}
    return WORDS if isinstance(it, str) and name not in kept else it
json.dump(swap(week), open(sys.argv[2], "w"))
PY
drawn no && ok "a week whose every word is Typst is drawn" || fail "its words ran"
same "and shown as it is written" 1 "$(typst query "$page_dir/reading.typ" 'heading.where(level: 1)' | grep -cF '#panic(\"ran\") *b* _i_ $x$ <key> @key = H \\ ')"
for field in expect best; do
  sed "0,/\"id\": \"TB-101\"/s//\"$field\": \"E0507\", &/" "$here/week-sample.json" >"$page_dir/week.json"
  drawn no && fail "drew a page with a ticket's $field" || has "a ticket's $field stops the page" "holds a ticket's answer" "$(cat "$T/said")"
done
say 2026-w47; left_are "shell theirs"; same "and nothing opens" "1 shell theirs" "$(cat "$T/done") $(windows)"
has "with the reason where it was typed" "holds a ticket's answer" "$(cat "$T/said")"
cp "$here/week-sample.json" "$page_dir/week.json"; printf '// an older page, or mine \351\n' >"$page_dir/reading.typ"
say 2026-w47; same "a week's page is drawn as this version draws it" 0 "$(cat "$T/done")"
has "and what was there is kept" "// an older page, or mine" "$(cat -v "$page_dir/reading-before-1.typ")"
cp "$here/week-sample.json" "$HOME/readings/first/week.json"; mine=$(sha256sum <"$HOME/readings/first/reading.typ")
say first; same "a reading of mine with a week.json of its own is left alone" "$mine" "$(sha256sum <"$HOME/readings/first/reading.typ")"
say 2026-w47; say stop; [ ! -e "$page_dir/reading-before-2.typ" ] && ok "an unchanged one isn't" || fail "kept a copy of the same page"
mkdir "$HOME/readings/2026-w01"; echo "= Mine" >"$HOME/readings/2026-w01/reading.typ"
say 2026-w01; same "a page of mine named like a week, with no week there, opens as it is" "0 = Mine" "$(cat "$T/done" "$HOME/readings/2026-w01/reading.typ" | paste -sd' ')"; say stop
sed 's#some-ui.rust-desk-week/1#some-ui.rust-desk-week/2#' "$here/week-sample.json" >"$page_dir/week.json"
drawn no && fail "drew an unknown format" || has "an unknown format is refused in words" "a format this page doesn't know" "$(cat "$T/said")"

# Home: pairing, the week from there, and the work told.
token=$HOME/.local/state/reading/desk-token
mv "$page_dir" "$T/a-week"; say 2026-w47; same "with no pairing and no week here, nothing opens" 1 "$(cat "$T/done")"
has "and it says what to run" "run \`reading pair\`" "$(cat "$T/said")"
python3 "$here/fake-home.py" "$T/home-is" "$home_port" & fake=$!
trap 'kill $fake 2>/dev/null || true; tmux kill-server 2>/dev/null || true; sleep 0.5; rm -rf "$T"' EXIT
for _ in $(seq 1 50); do (exec 8<>"/dev/tcp/127.0.0.1/$home_port") 2>/dev/null && break; sleep 0.1; done
types() { # `reading pair`, with $1 typed at its prompt
  rm -f "$T/done"; tmux send-keys -t "$shell" "clear; $reading pair; echo \$? >$T/done" Enter
  vim=$shell; until_ok shows "won't show as you type"; tmux send-keys -t "$shell" "$1" Enter
  for _ in $(seq 1 100); do [ -s "$T/done" ] && return 0; sleep 0.1; done; fail "pairing didn't finish"
}
types WRONG111; same "a wrong code pairs nothing" "1 no" "$(cat "$T/done") $([ -e "$token" ] && echo yes || echo no)"
types ABCD1234; same "the right one does" 0 "$(cat "$T/done")"
has "and says for how long" "Paired. It lasts until" "$(tmux capture-pane -p -t "$shell")"
hasnt "neither the code nor the token is on screen" "ABCD1234" "$(tmux capture-pane -p -S - -t "$shell")"
hasnt "nor the token" "the-desks-token" "$(tmux capture-pane -p -S - -t "$shell")"
same "only its owner can read the token" "600 700" "$(stat -c %a "$token") $(stat -c %a "$(dirname "$token")")"

say week; same "the newest week comes from home and opens" 0 "$(cat "$T/done")"
same "as home gave it" "$(sha256sum <"$here/week-sample.json")" "$(sha256sum <"$HOME/readings/2026-w47/week.json")"
sed 's/"title": "Print each/"title": "NEWER Print each/' "$here/week-sample.json" >"$T/home-is/week"
say 2026-w47; same "a newer revision replaces it" 1 "$(grep -c NEWER "$HOME/readings/2026-w47/week.json")"
say 2026-w47; same "and an unchanged one isn't sent again" 1 "$(tail -1 "$T/home-is/asked" | grep -c 'GET /api/v1/rust-desk/weeks/2026-w47')"
echo down >"$T/home-is/mode"; say 2026-w47; same "with home away, the week that is here opens" 0 "$(cat "$T/done")"
has "and it says so" "Opened as it is here: home couldn't take it just now (503)" "$(cat "$T/said")"
good=$(sha256sum <"$HOME/readings/2026-w47/week.json")
for mode in cut '{}' '[1]' '<p>'; do
  echo "$mode" >"$T/home-is/mode"
  for name in week 2026-w47; do say $name; same "nor does an answer of $mode stop \`reading $name\`" "0 $good" "$(cat "$T/done") $(sha256sum <"$HOME/readings/2026-w47/week.json")"; done
done
has "which says so" "Opened as it is here: home's answer couldn't be read" "$(cat "$T/said")"
echo up >"$T/home-is/mode"; sed 's#rust-desk-week/1#rust-desk-week/2#' "$here/week-sample.json" >"$T/home-is/week"
say 2026-w47; same "a week in a newer format leaves the one here" "0 $good" "$(cat "$T/done") $(sha256sum <"$HOME/readings/2026-w47/week.json")"
has "and says why" "in a format this version of \`reading\` doesn't know" "$(cat "$T/said")"
sed '0,/"id": "TB-101"/s//"best": "A", &/' "$here/week-sample.json" >"$T/home-is/week"
say 2026-w47; same "so does one that can't be drawn" "0 $good" "$(cat "$T/done") $(sha256sum <"$HOME/readings/2026-w47/week.json")"
has "and that is said" "Opened as it is here: this week can't be drawn" "$(cat "$T/said")"
printf 'the-desks\ntoken' >"$token.odd"; cp "$token" "$T/token"; mv "$token.odd" "$token"
say 2026-w47; has "a damaged pairing is said" "pairing is damaged" "$(cat "$T/said")"; hasnt "without the token" "the-desks" "$(cat "$T/said")"; cp "$T/token" "$token"
mkdir -p "$HOME/readings/week"; echo "= Mine" >"$HOME/readings/week/reading.typ"
say week; has "a reading of mine named like a command is said, not hidden" "is a command" "$(cat "$T/said")"; rm -r "$HOME/readings/week"
echo down >"$T/home-is/mode"

log=$HOME/.local/share/rr/log/2026-w47-TB-101-1.log
same "an exercise opens with home away" 200 "$(exercise "$(key)" TB-101 1)"; wait_window TB-101-1
until_ok grep -q " open [0-9a-f]\{64\}\$" "$log"; ok "and its opening is noted"
if [ -n "$real_scratch" ]; then until_ok grep -q " ran .* 1 [0-9a-f]\{64\} main.rs" "$log"; ok "as is each run, with how it ended"; fi
hasnt "nothing of the program is in it" "struct Foo" "$(cat "$log")"
say stop
# A stretch that is over: two runs ten seconds apart on an earlier boot, the second changed and ending well.
told() { grep -c 'POST /api/v1/rust-desk/stretches' "$T/home-is/asked" || true; }
sha=$(printf x | sha256sum | cut -d' ' -f1)
printf '%s\n' "2026-11-17T10:00:00.000Z earlier 50.00 run $sha main.rs" "2026-11-17T10:00:10.000Z earlier 60.00 run $sha main.rs" "2026-11-17T10:00:11.000Z earlier 61.00 ran 60.00 0 $sha main.rs" >>"$log"
send() { "$reading" _send >"$T/said" 2>&1; }
send && fail "sent to a home that is down" || ok "sending fails while home is away"
say 2026-w47; has "and the next reading says what waits" "1 stretch of work not at home yet: home couldn't take it just now (503)" "$(cat "$T/said")"
echo refuses >"$T/home-is/mode"; send && fail "a refusal passed" || has "a refusal is said" "home refused work on 2026-w47 TB-101, exercise 1 (409)" "$(cat "$T/said")"
echo unpaired >"$T/home-is/mode"; send && fail "sent unpaired" || has "so is a pairing that ended" "run \`reading pair\`" "$(cat "$T/said")"
before=$(told); echo up >"$T/home-is/mode"; send && ok "and with home back, it goes" || fail "didn't go"
send; same "once" $((before + 1)) "$(told)"
same "with these facts and no others" '"week": "2026-w47", "ticket": "TB-101", "exercise": 1, "at": "2026-11-17T10:00:00.000Z", "seconds": 10, "runs": 2, "done": true}' "$(grep POST.*stretches "$T/home-is/asked" | tail -1 | sed 's/.*{"id": "[0-9a-f-]*", //')"
same "under the same id each time" 1 "$(grep POST.*stretches "$T/home-is/asked" | grep -o '"id": "[^"]*"' | sort -u | wc -l)"
ahead=${log/TB-101-1/TB-103-1}; printf '%s\n' "$(date -u -d '+3 days' +%Y-%m-%dT%H:%M:%S.000Z) ahead 50.00 run $sha main.rs" >"$ahead"
echo refuses >"$T/home-is/mode"; send && fail "a refusal passed" || has "work begun ahead of the clock is said to be" "TB-103, exercise 1 (it began ahead of the clock, and goes once that time has come)" "$(cat "$T/said")"
rm "$ahead"; echo up >"$T/home-is/mode"; send
other=${log/TB-101-1/TB-101-2}; sed 's/earlier/other/' "$log" | grep other >"$other"; mkdir "${other%.log}.sent"
printf '%s\n' "2026-11-18T10:00:00.000Z later 50.00 run $sha main.rs" >"${log/TB-101-1/TB-102-1}"
before=$(told); send && fail "a file here that can't be read passed" || has "what can't be read here is said" "couldn't read what was worked on 2026-w47-TB-101-2" "$(cat "$T/said")"
same "and the rest still goes" $((before + 1)) "$(told)"
say 2026-w47; same "and no reading is stopped by it" 0 "$(cat "$T/done")"; has "which says it" "couldn't read what was worked on" "$(cat "$T/said")"
rm -r "${other%.log}.sent" "$other" "${log/TB-101-1/TB-102-1}"*; send; before=$(told)
say 2026-w47; hasnt "then nothing is said to wait" "not at home" "$(cat "$T/said")"; say stop
kill $fake
echo "all good"
