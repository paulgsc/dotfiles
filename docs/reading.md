# Readings: a page whose code links open in Vim

A reading is a Typst page about some code. It shows in the browser on Windows, and a click
on a code link opens that file in Vim on the server, at the line and the version the page
was written about.

## Use it

On the server, inside tmux:

| Type | What happens |
| --- | --- |
| `reading` | lists your readings |
| `reading NAME` | opens `~/readings/NAME/reading.typ`, or makes it from a template first |
| `reading practice` | seven steps, about five minutes, to learn the note keys below |
| `reading stop` | closes everything it opened, and nothing else |

`reading NAME` opens the source in Vim in a new window, starts the page, and prints its
address in the pane you typed in. Ctrl+click it in Windows Terminal. Saving in Vim updates
the page.

Opening a second reading, or the same one again, closes the first one's windows. If a file
in one of them has unsaved text, it says which and closes nothing.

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

Notes are in `~/readings/notes.md`. Neither they nor the readings are in this repository. If a
note's window dies before `:x`, the next code window you open puts what you had typed among the
notes. If a window dies while you're editing `:Notes` itself, the next `reading NAME` says how
to get that text back.

## Write one

The template has definitions, the law that should hold, and where the code keeps it or
breaks it. A link is a repository, a full 40-character commit, a file and a line:

```typst
#code("some-ui", "82146bb87dd280693a75e2e479dfdfc8552694ef", "apps/www/src/lib/home-link/pace.ts", 45)
```

`REPOS` in `pkgs/reading/reading.py` lists the repositories a link may open. Each is checked
out at `~/dev/<name>`. When a reading starts, it fetches the linked commits you don't have
yet, over https, without moving a branch. A link you add later is fetched when clicked.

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
- `:TypstPreview` keeps its own port, 3141, and works beside this.

`pkgs/reading/test.sh` runs all of it in a throwaway home and tmux server. CI runs it too.
