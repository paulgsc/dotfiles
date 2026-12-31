// `reading` passes a fresh key and the opener's address each time it starts. Keep them out of this file.
#let key = sys.inputs.at("key", default: "")
#let opener = sys.inputs.at("opener", default: "http://localhost:3142")
#let code(repo, at, file, line) = link(
  opener + "/open?key=" + key + "&repo=" + repo + "&at=" + at + "&file=" + file + "&line=" + str(line),
  box(text(fill: rgb("#0b57d0"), size: 0.92em, raw(file.split("/").last() + ":" + str(line)))),
)
// The versions as merged. `reading` opens links into some-ui and server only, so the command that
// brings this page puts dotfiles' commits in the server checkout beside its own.
#let nix = code.with("server", "e78e52c63b3e4ae503fec8138438a44cdc57f004")
// scratch isn't checked out here: these links open in the browser.
#let pad(line) = link(
  "https://github.com/paulgsc/scratch/blob/a4b6f03cee0adc91af776ec40d99ae5ed2f10966/scratch.sh#L" + str(line),
  box(text(fill: rgb("#0b57d0"), size: 0.92em, raw("scratch.sh:" + str(line)) + [ (web)])),
)
#let home = code.with("server", "697c16c4650a4262b28c7c7806a32e10eadb2629")
#let app = code.with("some-ui", "a039d5a506490e6c84bed6096f52b9c99b02e316")
#let D = "pkgs/reading/desk.py"
#let R = "pkgs/reading/reading.py"
#let H = "apps/servers/file_host/src/"

#set document(title: "Your desk and home: what would run")
#set page(width: 17cm, height: auto, margin: (x: 1.6cm, y: 1.8cm))
#set text(size: 11.5pt)
#set par(leading: 0.75em, spacing: 1.25em)
#set list(spacing: 1em)
#set table(inset: 7pt, stroke: 0.5pt + rgb("#c3c9d4"), align: left + top)
#show table: set text(size: 0.86em)
#show table: set par(leading: 0.55em)
#show heading.where(level: 1): set text(size: 20pt)
#show heading.where(level: 2): set text(size: 14.5pt)
#show heading: set block(above: 1.9em, below: 0.9em)

#let law(body) = block(width: 100%, inset: 11pt, radius: 4pt, stroke: 0.8pt + rgb("#8a93a6"), breakable: false, body)
#let check(q, a) = block(
  width: 100%, inset: 11pt, radius: 4pt, fill: rgb("#eef3ee"), breakable: false,
  [*Check it yourself.* #q #v(0.2em) #text(size: 0.9em, fill: rgb("#3c4a3c"))[_What you should find:_ #a]],
)
#let mark(word) = text(size: 0.82em, fill: rgb("#8a4b00"), weight: "bold")[\[#word\]]
#let derived = mark("derived")
#let read = mark("read in the code")
#let tested = mark("tested")
#let untried = mark("not tried")

= Your desk and home: what would run

This page is for one decision: whether to let this program run on your NixOS machine, and how much of it. Blue links open the code in Vim, at the version that merged. Each claim says how it is known: #derived follows from the others, #read is what the code says, #tested ran on a throwaway setup, #untried has not run anywhere yet.

== 1. Two states: installed and running

Let $M$ be your machine and $H$ be home, which runs on $M$ too. The program talks to $H$ at this machine's own loopback address: #nix(D, 19).

Your nightly upgrade installs whatever is on `main`: #nix("nixos/auto-upgrade/default.nix", 69). So the files arrive without you. Let $A$ be the set of the program's parts that act with nothing typed or clicked.

#law[
  *The law you asked for.* $A = emptyset$ until you say otherwise.
]

It holds since dotfiles\#82. Before it, $A$ had one element, a timer that sends work home every five minutes. Its definition is still installed, and nothing starts it: #nix("home-manager/home.nix", 142). #read

A machine that installed dotfiles\#81 without \#82 may still have the timer running. To check yours, `systemctl --user list-timers reading-send.timer` should list none. If it lists one after an upgrade that includes \#82, `systemctl --user stop reading-send.timer` ends it. Before that upgrade, it starts again at your next login. #untried

Everything else happens when you type or click:

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  table.header([*You*], [*It reads*], [*It writes*], [*It sends*]),
  [`reading pair`], [the code you type], [the token, #nix(D, 123)], [the code, to $H$, #nix(D, 114)],
  [opening any reading], [the page, the logs], [a copy of each file you open, in a cache], [the commits its links name, to GitHub, #nix(R, 322)],
  [`reading week`, besides], [the token], [the week, if $H$'s is newer, #nix(D, 160), and its page. One you changed is kept beside it], [the token and a week's name, to $H$],
  [a click on an exercise], [the open page], [its folder, #nix(R, 534) (an older one is moved out of the cache), and a line in its log, #nix(D, 197)], [nothing to $H$. Nix may download the scratchpad and Rust. The program may send anything],
  [a save in it], [its `main.rs`], [two lines in the log, #pad(116)], [nothing, but for what the program sends],
  [the timer, if on], [the logs, the token], [which stretches $H$ has, #nix(D, 310), or why it couldn't send], [stretches, to $H$, #nix(D, 303)],
)

An open reading listens on three ports of this machine only, until `reading stop`: #nix(R, 610). A click needs a random key. While a reading is open, any program on this machine, of any account, could read that key and use it to run that page's exercises.

== 2. The weakest point: an exercise runs as you

Let $"can"(p)$ be what a process $p$ may read and change. A click compiles and runs the page's program before you have read it, and every save runs it again: #pad(183). There is no sandbox, so for an exercise $e$

$ "can"(e) = "can"("you"). $

#law[
  *The law one would want.* $"can"(e) subset.neq "can"("you")$: an exercise touches its own folder only.
]

It does not hold. An exercise could read and change your files, your keys and the logs, and use the network. Your account is in the `docker` group, #nix("nixos/configuration.nix", 258), which is as good as root. Home runs in Docker on this machine and keeps its database in a folder of it, #home("infra/compose/file_host.yml", 49). So an exercise could also read or change *everything home holds, with no token*. It could leave something running after its window closes. #read

Two facts set the size of this:
- The programs are written by the weekly routine, which is a model, and reach you through $H$. You see them on the page, but a click does not wait for you.
- The scratchpad is taken from its repository's `main`, with no fixed version: #nix(R, 40). It too runs as you.

This has been so for exercises in any reading since dotfiles\#80. Pairing adds little to it: the token opens less than an exercise could already reach. The token matters if it leaves this machine.

== 3. The token as a set of abilities

Pairing trades a one-time code for a token $t$. It is in one file, readable by you alone (#nix(D, 94), #nix(D, 122)), and $H$ keeps only a hash of it: #home(H + "auth/cookie.rs", 82).

#law[
  *Bounded ability.* $"can"_H (t) = {"list your weeks", "read a week", "add a stretch"}$.
]

The three routes are at #home(H + "routes/rust_desk.rs", 32). The argument that there is no fourth: every other route finds who is asking through one function, #home(H + "auth/cookie.rs", 60), which reads a cookie or a `Bearer` header. This token travels as `Desk`, which that function never looks at, and its hash has a prefix of its own, #home(H + "auth/cookie.rs", 44). So elsewhere the token finds nobody. #read Eleven other routes were tried with it, each three ways, and each refused: #home(H + "handlers/rust_desk.rs", 306). #tested A few routes at $H$ ask nobody who they are. Those are open to any program that reaches $H$, token or not.

*Reading* is a projection $pi$ onto a written list of fields, #home("crates/db/rust_round/src/desk.rs", 53). A field added to a week later is outside the list, so it stays at $H$. A ticket's own answer is not on the list. An exercise's is, because it is the page's answer key.

*Whoever holds $t$* and can reach $H$ could therefore read your weeks and add false work, which you can't remove afterwards. They could fill a week, which holds 1,000 stretches, #home("crates/db/rust_round/src/desk.rs", 43), and your own would then be refused for that week. With the token alone they could not read a recording, an answer you sent, or anything on your phone. #derived

$t$ lapses 30 days after its last use, unless home is set otherwise: #home(H + "config.rs", 466). Their use counts too, #home("crates/db/auth/src/repository.rs", 655), so in their hands it lasts until you unpair, pair again or sign out everywhere.

#check[
  Open #home(H + "routes/rust_desk.rs", 32). Does any of the three change or remove something you made?
][
  No. Two read. The third adds, and the table it adds to refuses a change: #home("migrations/20261230000200_create_rust_desk.up.sql", 70).
]

== 4. Work as a function of the log

Each exercise of a week has a log $L$, a sequence of lines: when it was opened, and each run's start, end and exit status. A line holds a hash of the file, never its text: #pad(149).

Let $u$ be a line's uptime, the seconds since $M$ started. A *stretch* is a longest run of openings and runs, within one start of $M$, whose neighbours satisfy $u_(i+1) - u_i <= 600$. Its length is $u_"last" - u_"first"$. So the stretches are a function $S(L)$ of the log alone: #nix(D, 215).

Opening an exercise runs it once. If its file is unchanged, that run isn't counted, and a stretch with no other run is not sent, #nix(D, 278). Time after your last save isn't counted, nor is a pause over ten minutes. A shorter pause is, even if you were away, and two exercises worked in turn can count the same minutes. So a length is an estimate of your work, not a limit on it. #read Setting the clock changes no length, and no stretch crosses a restart. #tested

#law[
  *The prefix law.* If a stretch $s in S(L)$ is over, then $s in S(L dot x)$, unchanged, for every later addition $x$.
]

*Why.* $s$ is called over once more than $600 + 60$ seconds passed since its last line, #nix(D, 212). A line added after that has $u - u_"last" > 600$, so it starts another stretch, #nix(D, 245). A result that arrives so late is ignored too, #nix(D, 237). #derived

*Where it breaks.* Both cases are rare. If home was already told of the stretch, it keeps the first version, and the change never reaches it. #read
- A run takes its time, then writes its line. If over 60 seconds pass between, as when the machine is put to sleep in that moment, the line lands inside a stretch already over. #derived On the throwaway setup, 8 to 24 milliseconds passed. #tested
- An opening's line cut short, as by a full disk, with a run written on its end, is read as an opening. For a run's line this is guarded, #nix(D, 240). For an opening's it is not: a fault, found while checking this page. #read

An exercise is "done" when a program changed from the page's own compiled and exited 0. An exercise's program can write to its log, so these numbers are a record for you, not proof.

== 5. Sending, and saying it twice

A stretch's name is a function of the log's facts: $n(s) = "uuid5"("exercise", "start of" M, u_"first", "time")$, #nix(D, 281). What is sent has eight fields and no more, #nix(D, 283): the name, week, ticket, exercise, start time, seconds, runs, and done. $H$ refuses any other field: #home("crates/db/rust_round/src/desk.rs", 223).

#law[
  *Idempotence.* Let $f_s$ be "send $s$" and $K$ what $H$ keeps. Then $f_s (f_s (K)) = f_s (K)$.
]

By the prefix law the second sending is the same bytes under the same name, and $H$ keeps a name once: #home("crates/db/rust_round/src/desk.rs", 330). A stretch is marked as sent only after $H$ answers that it has it, #nix(D, 304). So, where the prefix law holds, a lost answer costs one repeat, never a double. #tested

#table(
  columns: (auto, 1fr),
  table.header([*If*], [*Then*]),
  [$H$ is away], [A week already here opens as it is. Exercises open, since a click never asks $H$. Work stays and goes later. #tested],
  [$H$ sends a week that can't be drawn], [The one here is left alone: #nix(D, 158). #tested],
  [the clock was ahead], [Work begun then is refused until that time comes, and keeps the wrong start time. #tested],
  [you never pair], [Nothing is asked or sent. Exercises of a week already here are still logged. #read],
  [the timer stays off], [Work stays in the logs, and *nothing tells you it is waiting*. #read],
)

#check[
  At #nix(D, 304), which answers count as "home has it"?
][
  Only 200 and 201. Every other answer leaves the stretch to be sent again.
]

== 6. What stays, what leaves, and undoing it

- *Never sent to home:* what you type, any file's text, its name or hash, your notes. #read Of the exit statuses it hears only `done`.
- *Kept on $M$ until you delete it:* the logs, the exercise folders, the weeks. Nothing tidies them.
- *Kept at home:* the eight fields and when they arrived, under your account. You can't delete one stretch: they go only with the account, #home("migrations/20261230000200_create_rust_desk.up.sql", 76).

The app's part is one panel, Settings, Account, Your desk. It shows the code, says until when you are paired, and unpairs: #app("apps/www/src/lib/auth/desk/home.ts", 41).

*To undo it:*
+ *Unpair in the app,* in a browser. Home removes the token's row, #home("crates/db/auth/src/repository.rs", 682), and the next request with it is refused. Signing out everywhere does the same.
+ *Stop the timer* if you turned it on: `systemctl --user stop reading-send.timer`, and take its line out again. Until an upgrade has installed that, it starts again at your next login.
+ *Delete the token's file* yourself: `rm ~/.local/state/reading/desk-token`. No command here does it. After step 1 it opens nothing.
+ *Delete the logs* if you want: `rm -r ~/.local/share/rr/log`. Work not yet sent goes with them.
+ *To remove the desk's part,* revert dotfiles\#82 and \#81 in one pull request: \#82's revert alone turns the timer on. Links and exercises stay, since they came earlier.
+ *To remove all of it,* run `reading stop`, do step 5, and take `reading` out of your packages, #nix("home-manager/home.nix", 85). The next nightly upgrade takes them out.

None of this undoes what an exercise's program may have done (section 2).

== 7. What was tried

- *Tested:* the desk's side with 219 checks against a stand-in for home, and home's side with its whole test suite.
- *Once, end to end, on a throwaway setup:* the real app, home's real server and the real commands. It paired, read a week, ran one exercise, sent its stretch twice and had it kept once, then was unpaired and refused.
- *Not tried on your machine:* pairing, fetching a week, counting or sending. The timer has never fired anywhere. Only the command it runs has been tried.

== 8. The decisions that are yours

+ *How far to go.* Each step contains the one before:
  - *Nothing:* type none of it. Being installed does nothing.
  - *Read:* pair, and open weeks. Work is logged on $M$ and not sent, and nothing tells you it is waiting.
  - *Count:* turn the timer on as well. It is one line in dotfiles, and arrives with the next upgrade.
  - Whichever you choose, clicking an exercise is a decision of its own, by section 2.
+ *Whether exercises should run confined.* The law in section 2 could be made true: no network, no home folder, no Docker, only the exercise's own folder. It isn't built.
+ *Whether the scratchpad should be held to a fixed version,* so that a change to it reaches you only when you take it. That isn't built either.
+ *Whether you want to be told* that work is waiting while the timer is off.

My advice is to settle the second and third before you click any exercise, paired or not. Both run code as you. The token's own risk is bounded by its three abilities, and theirs by nothing.
