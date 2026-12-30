// Practice for note.vim, made once by `reading practice`.
#set document(title: "Practice: notes on a reading")
#set page(width: 17cm, height: auto, margin: (x: 1.6cm, y: 1.8cm))
#set text(size: 11.5pt)
#set par(leading: 0.75em, spacing: 1.25em)
#show heading.where(level: 1): set text(size: 20pt)
#show heading.where(level: 2): set text(size: 14.5pt)
#show heading: set block(above: 1.9em, below: 0.9em)

#let key = sys.inputs.at("key", default: "")
#let opener = sys.inputs.at("opener", default: "http://localhost:3142")
#let code(file, line) = link(
  opener + "/open?key=" + key + "&repo=some-ui&at=82146bb87dd280693a75e2e479dfdfc8552694ef&file=" + file + "&line=" + str(line),
  box(text(fill: rgb("#0b57d0"), size: 0.92em, raw(file.split("/").last() + ":" + str(line)))),
)
#let L = "apps/www/src/lib/home-link/"
#let try(n, do, see) = block(
  width: 100%, inset: 11pt, radius: 4pt, fill: rgb("#eef3ee"), breakable: false,
  [*Step #n.* #do #v(0.2em) #text(size: 0.9em, fill: rgb("#3c4a3c"))[_You should see:_ #see]],
)

= Practice: notes on a reading

Do these seven steps once, about five minutes.

== The model

Let $C$ be the claims of a reading, $S$ the points of the source (repository, version, file, line), and $J$ your judgments. The reading is a map $r : C -> S$. A note is a pair
$ (s, j) in S times J. $
Vim fills in $s$. You write only $j$. Because $s$ fixes the version, a note keeps its meaning after the code changes.

A note moves through three states:
$ "written" arrow.r.long^(#raw(":x")) "kept" arrow.r.long^(#raw(":NotesCopy")) "copied" $
No arrow deletes a note once it is kept.

== The steps

`\n` means two keys in Vim: backslash, then n. If Vim shows `-- INSERT --`, press Esc before typing a command.

#try(1)[Click #code(L + "pace.ts", 45).][A new tmux window with Vim, on `BURST = 20`.]
#try(2)[Press `\n`. Type `practice one`. Press Esc, type `:x` and press Enter.][A small window opens at the bottom, ready to type in, then closes. The code is unchanged.]
#try(3)[Press `V`, then `j`, to select two lines. Press `\n`, type `practice two`, then Esc, `:x`, Enter.][The same window. This note belongs to both lines.]
#try(4)[Press `\n`, type `not this one`, then Esc, `:q!`, Enter.][The window closes and nothing is kept.]
#try(5)[Type `:Notes`, Enter. Press `gg`, then `w` three times, then `gF`.][First your notes, `practice one` and `practice two`, each under its address and its code. Then `gF` opens the first note's code at its line. If you already had notes, `gg` is on your oldest one.]
#try(6)[Type `:qa`, Enter, to close Vim. Click #code(L + "pace.ts", 46), press `\n`, type `cut off`, and close the tmux window without saving: Ctrl-b, then `&`, then `y`. Click the link again and type `:Notes`, then press `G`.][`cut off` is among your notes: an unsaved note is recovered the next time a link opens Vim. Every link you click uses that one window.]
#try(7)[Type `:NotesCopy`, Enter, then paste into any Windows program.][The notes, as text. Vim says how many it copied. Type `:NotesCopy` again: there is nothing new.]

To clear the practice, open `:Notes`, type `:%d`, Enter, then `:w`, Enter. *That empties the whole file*, so do it only now, before your first real note.

== Where notes live

- *Place.* One plain text file on home, `~/readings/notes.md`, for every reading. It is in no repository.
- *Lifetime.* No program here deletes it or shortens it. It survives closing Vim, tmux, and restarting home.
- *Size.* With $n$ notes, the size grows as $O(n)$, a few hundred bytes each. A thousand notes stay well under a megabyte.
- *Repeats.* Copying doesn't grow with the file: `:NotesCopy` takes only notes added since the last copy. `:NotesCopy!` takes all of them again.

== What can lose a note

- `:q!` in the note's window. That is its meaning.
- Deleting it yourself in `:Notes` and saving with `:w`. The file as it was before your last such edit stays beside it, as `notes.md.before`.
- Losing home's disk. Until you copy the notes, that file is the only copy.
- Copying something else before you paste. The notes are still in the file: use `:NotesCopy!`.

== How they reach the coordinator

`:NotesCopy`, then paste into the chat. Nothing is sent by itself. The address in each note is enough for the coordinator to open the same line, and to answer each judgment: a defect, a preference to write down as a rule, or a disagreement with its reason.
