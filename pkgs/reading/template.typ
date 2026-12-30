// `reading` passes a fresh key and the opener's address each time it starts. Keep them out of this file.
#let key = sys.inputs.at("key", default: "")
#let opener = sys.inputs.at("opener", default: "http://localhost:3142")

// A link that opens a file in Vim at one line: repository, full 40-character commit, file, line.
#let code(repo, at, file, line) = link(
  opener + "/open?key=" + key + "&repo=" + repo + "&at=" + at + "&file=" + file.replace("+", "%2B").replace("[", "%5B").replace("]", "%5D") + "&line=" + str(line),
  box(text(fill: rgb("#0b57d0"), size: 0.92em, raw(file.split("/").last() + ":" + str(line)))),
)
// Name a version once, then link into it: #app("apps/www/src/lib/home-link/pace.ts", 45)
#let app = code.with("some-ui", "82146bb87dd280693a75e2e479dfdfc8552694ef")

// An exercise: its ticket, its number there, its title, and a whole Rust program that uses only std.
// A click opens it in a scratchpad that is kept. #exercise("QM-311", 1, "Move out of a Vec")[```rust fn main() {} ```]
#let exercise(ticket, n, title, body) = {
  let program = if type(body) == str { body } else if body.func() == raw { body.text } else { body.children.find(it => it.func() == raw).text }
  [#metadata((ticket: ticket, n: n, program: program)) <exercise>]
  link(
    opener + "/open?key=" + key + "&ticket=" + ticket + "&n=" + str(n),
    box(text(fill: rgb("#0b57d0"), [#title (open the scratchpad)])),
  )
}

#set document(title: "@NAME@")
#set page(width: 17cm, height: auto, margin: (x: 1.6cm, y: 1.8cm))
#set text(size: 11.5pt)
#set par(leading: 0.75em, spacing: 1.25em)
#show heading.where(level: 1): set text(size: 20pt)
#show heading.where(level: 2): set text(size: 14.5pt)
#show heading: set block(above: 1.9em, below: 0.9em)

#let law(body) = block(
  width: 100%, inset: 11pt, radius: 4pt, stroke: 0.8pt + rgb("#8a93a6"), breakable: false, body,
)
#let check(q, a) = block(
  width: 100%, inset: 11pt, radius: 4pt, fill: rgb("#eef3ee"), breakable: false,
  [*Check it yourself.* #q #v(0.2em) #text(size: 0.9em, fill: rgb("#3c4a3c"))[_What you should find:_ #a]],
)

= @NAME@

== 1. Definitions

Let $b$ be the requests the phone may send at once: #app("apps/www/src/lib/home-link/pace.ts", 45). Let $rho$ be the requests a second after that: #app("apps/www/src/lib/home-link/pace.ts", 46).

== 2. The law

#law[
  *Name of the law.* In any window of length $t$, the requests sent satisfy $N(t) <= b + rho t$.
]

== 3. Where the code keeps it, or breaks it

#check[
  A question the code can settle, with a link to where to look.
][
  The answer.
]
