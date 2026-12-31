// A week of Rust Rounds, drawn from week.json beside this file: the same page for the same file.
#let week = json("week.json")
#assert(
  week.at("schema", default: "") == "some-ui.rust-desk-week/1",
  message: "week.json is in a format this page doesn't know. Update this machine, then open it again",
)

#set document(title: "Rust Rounds " + week.id, date: none)
#set page(width: 17cm, height: auto, margin: (x: 1.6cm, y: 1.8cm))
#set text(size: 11.5pt)
#set par(leading: 0.75em, spacing: 1.25em)
#show heading.where(level: 1): set text(size: 20pt)
#show heading.where(level: 2): set text(size: 14.5pt)
#show heading.where(level: 3): set text(size: 12pt)
#show heading: set block(above: 1.9em, below: 0.9em)

// Words as the week has them, each `name` in ticks drawn as code. A tick with no partner stays.
#let say(words) = {
  let parts = words.split("`")
  if calc.even(parts.len()) { parts = (..parts.slice(0, -2), parts.slice(-2).join("`")) }
  for (i, part) in parts.enumerate() { if calc.odd(i) { raw(part) } else { part } }
}
#let small(body) = text(size: 0.85em, fill: rgb("#4b5563"), body)
#let program(source, lang) = block(
  width: 100%, inset: 9pt, radius: 4pt, fill: rgb("#f3f4f6"), text(size: 0.85em, raw(source, lang: lang, block: true)),
)
#let excerpt(it) = [
  #code(it.repo, it.commit, it.path, it.lines.at(0)) #small[#it.repo, #it.path]
  #program(it.text, it.path.split(".").last())
]
#let steps(them) = enum(..them.map(say))
#let points(them) = list(..them.map(say))

#let result(it) = {
  if it.kind == "whatIf" [
    Its command ended with status #it.ran.status. The end of what it printed:
    #program(it.ran.tail, none)
  ] else if it.expect.outcome == "compile-error" {
    let code = it.expect.at("code", default: none)
    if code == none [It doesn't compile, and the compiler gives the error no code.] else [It doesn't compile: the error is #raw(code).]
  } else if it.expect.outcome == "prints" [
    It compiles, runs and prints:
    #program(it.expect.stdout, none)
  ] else if it.expect.outcome == "panics" [It compiles, and panics when it runs.] else if it.expect.outcome == "throws" [
    It compiles, and throws when it runs.
  ] else { panic("this page doesn't know the outcome " + it.expect.outcome) }
}

#let item(ticket, n, it) = [
  === Exercise #n. #say(it.title)
  #say(it.why)

  #small[Builds toward #if it.forks.len() == 1 [question] else [questions] #it.forks.map(str).join(", "). Words it works on: #it.keywords.map(say).join(", ").]

  #if it.kind == "starter" [
    #if it.language == "rust" {
      exercise(ticket, n, "Open exercise " + str(n), it.starter)
    } else if it.language == "typescript" [
      _A TypeScript exercise doesn't open from this page yet. Its program is here to copy._
    ] else { panic("this page doesn't know the language " + it.language) }
    #program(it.starter, it.language)
    *Try, in order*
    #steps(it.tries)
  ] else if it.kind == "tour" [
    #small[It reads the decision #it.decision.]

    #for stop in it.stops [
      #say(stop.says)

      #excerpt(stop.code)
    ]
  ] else if it.kind == "whatIf" [
    *What if:* #say(it.question)

    _This one doesn't open from the page yet. The phone's commands make its branch. It is a patch to #it.repo at #raw(it.base.slice(0, 10)):_
    #program(it.patch, "diff")
    What shows the answer: #raw(it.run)
  ] else { panic("this page doesn't know an exercise of the kind " + it.kind) }

  *Be clear on*
  #points(it.clarity)
]

= Rust Rounds, #week.id

#small[Open from #week.opens.slice(0, 10) to #week.due.slice(0, 10).]

#say(week.story)

*Your role.* #say(week.role) \
*For.* #say(week.audience)

#table(
  columns: (auto, 1fr, auto), stroke: 0.5pt + rgb("#c5cad3"), inset: 7pt,
  [], [*What must hold*], [*Target*],
  ..week.sla.map(row => (raw(row.id), say(row.what), say(row.target))).flatten(),
)

The tickets' questions have no answers on this page. The exercises' answer key is the #link(<key>)[last page].

#for ticket in week.tickets {
  // Home leaves these out. If one ever arrives, no page is drawn.
  for field in ("expect", "ran", "bestFit", "best") {
    assert(field not in ticket, message: "week.json holds a ticket's answer, so this page isn't drawn")
  }
  [
    == #ticket.id. #say(ticket.title)
    #say(ticket.spec)

    #if ticket.figures.len() > 0 { list(..ticket.figures.map(it => [#raw(it.id) #say(it.text)])) }

    #program(ticket.program, ticket.language)

    #if ticket.code.len() > 0 [
      *The real code*

      #ticket.code.map(excerpt).join()
    ]

    *The questions*

    #for (i, fork) in ticket.forks.enumerate() [
      *#(i + 1). #say(fork.question)*
      #for it in fork.options [
        - *#it.id.* #say(it.decision) #if it.recommended [#small[(the agent's recommendation)]] \
          #small[#say(it.why) Rests on: #say(it.model.name). Trades on #it.cites.join(", ").]
      ]
    ]

    #if ticket.readings.len() > 0 [
      *To read first*
      #for it in ticket.readings [
        - #link(it.url)[#say(it.what)], #say(it.part). About #it.minutes #if it.minutes == 1 [minute] else [minutes]. #say(it.why)
      ]
    ]

    #for (i, it) in ticket.academy.enumerate() { item(ticket.id, i + 1, it) }
  ]
}

#pagebreak()
= Answer key <key>

What each exercise's program does as given. Guess first, then run it, then look here. This says what happens, not why.

#for ticket in week.tickets {
  for (i, it) in ticket.academy.enumerate() {
    if it.kind != "tour" [
      === #ticket.id, exercise #(i + 1). #say(it.title)
      #result(it)
    ]
  }
}
