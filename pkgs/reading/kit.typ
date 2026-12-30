// `reading` passes a fresh key and the opener's address each time it starts. Keep them out of this file.
#let key = sys.inputs.at("key", default: "")
#let opener = sys.inputs.at("opener", default: "http://localhost:3142")

// A link that opens a file in Vim at one line: repository, full 40-character commit, file, line.
#let code(repo, at, file, line) = link(
  opener + "/open?key=" + key + "&repo=" + repo + "&at=" + at + "&file=" + file.replace("+", "%2B").replace("[", "%5B").replace("]", "%5D") + "&line=" + str(line),
  box(text(fill: rgb("#0b57d0"), size: 0.92em, raw(file.split("/").last() + ":" + str(line)))),
)
// An exercise: its ticket, its number there, its title, and a whole Rust program that uses only std.
// A click opens it in a scratchpad that is kept. #exercise("QM-311", 1, "Move out of a Vec")[```rust fn main() {} ```]
#let exercise(ticket, n, title, body) = {
  let program = if type(body) == str { body } else if body.func() == raw { body.text } else { body.children.find(it => it.func() == raw).text }
  [#metadata((ticket: ticket, n: n, program: program)) <exercise>]
  link(
    opener + "/open?key=" + key + "&ticket=" + ticket + "&n=" + str(n),
    box(text(fill: rgb("#0b57d0"), [#title (scratchpad)])),
  )
}

