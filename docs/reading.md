# Readings: a page whose links open code in Vim, and exercises in a scratchpad

A reading is a Typst page about some code. It shows in the browser on Windows, and a click
on a code link opens that file in Vim on the server, at the line and the version the page
was written about.

## Use it

On the server, inside tmux:

| Type | What happens |
| --- | --- |
| `reading` | lists your readings |
| `reading NAME` | opens `~/readings/NAME/reading.typ`, or makes it from a template first |
| `reading get NAME REPOSITORY@COMMIT:PATH` | saves a page from GitHub as `NAME`, unless it is here already. Opens nothing |
| `reading week` | opens the newest week of Rust Rounds, from home |
| `reading pair` | pairs this machine with home, once |
| `reading practice` | seven steps, about five minutes, to learn the note keys below |
| `reading stop` | closes everything it opened, and nothing else |

`reading NAME` opens the source in Vim in a new window, starts the page, and prints its
address in the pane you typed in. Ctrl+click it in Windows Terminal. Saving in Vim updates
the page.

Opening a second reading, or the same one again, closes the first one's windows. If a file
in one of them has unsaved text, it says which and closes nothing.

## Bring one from GitHub

```
reading get desk dotfiles@8645f1d8a5d8631eaf66cb75650fcaa3ca361f1e:readings/desk.typ
reading desk
```

The first saves the page, the second opens it. `get` is safe to run again, and works outside tmux:

- **The first write wins.** The page is saved only when `~/readings/NAME/reading.typ` isn't there,
  whole or not at all, also when two run at once. It says `Saved`, or `Already there, and nothing
  changed`. To have another version too, get it under another name.
- **Only from `dotfiles`, `server` and `some-ui`** of this account, at a full commit that is on the
  main branch. GitHub hands out a fork's commits under the same address, so those are refused.
- **It runs and opens nothing.** Exercises on the page still run as you once you click them.
- The version's commits go into the checkout at `~/dev/<repository>`, or, for `dotfiles`, into
  `~/dev/server`, where the page's links look for them. No branch moves and no file there changes.
  Git may clear them away weeks later: opening the page brings back the ones it links to.
- When it fails, nothing was saved, and it says what to do.

`get`, `week`, `pair`, `stop` and `practice` can't be names to save under, nor can a week's. If you
have a reading named `get` from before, `reading get` says so, with the `mv` that renames it.

`reading NAME` still makes a blank page when there is none of that name, so run `get` first. If the
blank one came first and is untouched, `get` leaves it and gives the `rm` that makes room.

## In a code window

Vim opens read-only on the linked line. `:q` closes it. The next link you click opens in the
same window, in place of that file, so there is one Vim however many links you click. If you
have typed into a note there, or have unsaved text, that window is left alone and the link
opens in another. An empty note window, and a shell opened inside Vim with `:term`, are closed.

| Type | What happens |
| --- | --- |
| `\n` | a small window for a note on this line, or on the selected lines. `:x` keeps it, `:q!` drops it |
| `:Notes` | all your notes. `gF` with the cursor on a note's path goes back to the code |
| `:NotesCopy` | puts the notes you haven't copied yet on the Windows clipboard. `:NotesCopy!` takes all of them |
| `za` | folds the block that opens on this line, and unfolds it (any file in Vim, not only here) |

Notes are in `~/readings/notes.md`, and are never in this repository. Nor are your readings, but
for the few written here, in `readings/`. Nothing installs those: `reading get` brings one.

If a note's window dies before `:x`, the next code window you open puts what you had typed
among the notes. If a window dies while you're editing `:Notes` itself, the next `reading NAME`
says how to get that text back.

## In an exercise's window

A click on an exercise opens it in the [scratchpad](rust-scratchpad.md): Vim on `main.rs` on the
left, and on the right a pane that compiles, lints and runs it on every save. Two things differ
from `prefix S`:

- **It is kept.** The folder is `~/.local/share/rr/desk/<reading>-<ticket>-<number>`. The page's
  program is written there only when there is no `main.rs`, so your work is never written over.
  Closing the window deletes nothing, and the next click opens it as you left it. To start again
  from the page's program, delete the folder. One left in `~/.cache/rr/desk` by an older command
  is moved here on the first click, or, if this one is there already, beside it as `…-from-cache`.
  One that is a link, or holds a Vim's swap file, isn't moved: it is used where it is, unless
  this one is there.
- **One window each.** Clicking an exercise that is open shows its window. Clicks on code never
  use an exercise's window. `reading stop`, or opening another reading, closes exercises too,
  unless one has unsaved text: then it says which and closes nothing.

The first click after the toolchain was fetched or removed can take a few minutes. If the
scratchpad doesn't open, its window says so and waits for Enter. Nix can go on using an older
scratchpad for up to an hour after a new one is out. One too old to keep a folder is named as
such there, with the command that takes the new one.

## Write one

The template has definitions, the law that should hold, and where the code keeps it or
breaks it. A link is a repository, a full 40-character commit, a file and a line:

```typst
#code("some-ui", "82146bb87dd280693a75e2e479dfdfc8552694ef", "apps/www/src/lib/home-link/pace.ts", 45)
```

`REPOS` in `pkgs/reading/reading.py` lists the repositories a link may open. Each is checked
out at `~/dev/<name>`. When a reading starts, it fetches the linked commits you don't have
yet, over https, without moving a branch. A link you add later is fetched when clicked.

An exercise is a ticket, its number there, a title and a whole Rust program that uses only
`std`. The program can be a raw block, as here, or a string:

````typst
#exercise("QM-311", 1, "Move out of a Vec")[```rust
fn main() {}
```]
````

A reading made before exercises existed doesn't have `#exercise`: copy its definition from
`pkgs/reading/kit.typ`.

## Rust Rounds' week

`reading week` opens the newest week home has, and `reading 2027-w01` that one. Each time, the
week is brought from home if home's is newer, as `week.json` beside the page, and the page is
drawn from it by `pkgs/reading/week.typ`, so the same week is the same page. If you had changed
`reading.typ` there, yours is kept beside it. With home away, a week that is here opens as it is,
and it says so.

- Rust exercises open from it. TypeScript exercises and what-ifs don't yet, and the page says so.
- The last page is the answer key, what each exercise's program does as given: an error's code, what it prints,
  or that it panics. It doesn't say why.
- A ticket's questions have no answers on it. A file that holds a ticket's answer, or a format the
  page doesn't know, opens nothing and says which. A reading that was open is closed by then.

### Pair this machine with home

Once: `reading pair`, then type the code a computer signed in to the app shows when you ask it
to pair your desk. The code isn't shown as you type. It lasts as a phone's pairing does, longer
each day it is used, and is ended from the app.

What home gives is a token, kept in `~/.local/state/reading/desk-token`, which only you can read.
It opens your weeks to read and lets work be added, and nothing else at home. An exercise's
program runs as you, so it could read that file. If you ever run one you shouldn't have, end the
pairing in the app and pair again.

### What is counted

Working an exercise of a week is counted by itself: from opening it to its last run, leaving out
any pause longer than ten minutes. The time after the last run isn't counted, and neither is
reading the page, which can't be seen. An exercise is done once a program changed from the page's
compiles, runs and exits 0. A run still going ten minutes after the last thing you did there
comes too late to say so. Opening an exercise runs it by itself, which isn't counted while its
file is unchanged.

Home is told which exercise, when, for how long, how many runs, and whether it was done. Never
what you typed. That is worked out from a log in `~/.local/share/rr/log`, which holds the times,
each run's exit status and a hash of the file, and stays on this machine.

The timer that tells home is off until the owner turns it on (`home-manager/home.nix`), so for
now work stays on this machine. Once it is on:

Every five minutes, `reading-send` (a user timer) tells home of work that is over, eleven minutes
after the last thing you did there. What home hasn't answered that it has stays here and goes
again. If it can't be told, opening a reading says how much waits and why, and
`journalctl --user -u reading-send` has each try. Work begun while this machine's clock was
ahead waits until that time has come, and keeps the time as it was written.

## Reach it from Windows

The page (3143) and the opener (3142) listen on 127.0.0.1 on the server, so ssh has to carry
them. In `~/.ssh/config` on the machine you ssh from:

```
Host YOUR-SERVER
  LocalForward 127.0.0.1:3142 127.0.0.1:3142
  LocalForward 127.0.0.1:3143 127.0.0.1:3143
```

`YOUR-SERVER` is the name you type after `ssh`, or after the `@`. A second ssh window can't
take the same ports: it prints a warning, connects anyway, and the first one keeps carrying
them. If you close the first, open a new one to get the page back.

## What guards it

- A click carries a random key, made new each time a reading starts. It isn't written to a
  file on the server or printed. Other accounts on the server could still get it while a
  reading is open, from the process list or from the page itself, and so could anything that
  reads your browser's history.
- The opener takes only the listed repositories, full commits, plain paths and line numbers.
  It opens a read-only copy from `~/.cache/readings`, and a file's modelines set nothing.
- An exercise's link carries only its ticket and number. The program comes from the page that is
  open, never from the link. A click compiles and runs it at once, before you have read it in
  Vim, and again on every save. It runs as you, with no sandbox: it can read and change what you
  can. So open only pages you trust.
- `:TypstPreview` keeps its own port, 3141, and works beside this.

`pkgs/reading/test.sh` runs all of it in a throwaway home and tmux server. CI runs it too.
