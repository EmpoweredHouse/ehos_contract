# Changelog

What changed in this package, version by version. The four packages of this repository share
this header: the engine `ehos_contract`, the dashboard `ehos_contract_web`, the credential verifier
`ehos_contract_auth` and the graph renderer `ehos_contract_graph`.

The format is [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and each package follows
[semantic versioning](https://semver.org/spec/v2.0.0.html) at its own version.

**A change that can move a verdict raises the MINOR version, and its line starts with
`**Moves a verdict:**`.** A verdict is anything the conformance report or the dashboard prints as a
number or a state: an overlay edge's state, a promise's verdict, a path counted as untraversed, a
run counted as exceeding a deadline, a declaration counted as changed. Wording, docstrings, tests
and fixtures do not move a verdict.

The rule exists because a report is arithmetic: two clients that run two engine versions get two
answers to the same question. `EhosContract.version/0` puts the version in the report, and this
file says what each version changed. No test can tell whether a change moves a verdict. The
`review-pr` skill asks it, and it alone lists the files that make a change a candidate.

**Every change a user of a package can see gets a line in its changelog, in its own pull request.**
A user is a host application's developer. What they see is the package's public API, its Mix
tasks, what it writes, what it verifies, what the dashboard reports, and the engine's `docs/`. The
line is a changie fragment: `changie new` asks for the package, the kind, the line, whether it is
breaking, the issue, and whether it moves a verdict. A pull request with no fragment says why on a
line of its description, `No changelog: <why>`. CI's Changelog check
(`.github/workflows/changelog.yml`) fails it otherwise. A breaking change is one that a host has to
act on when it upgrades, and its line starts with `**Breaking:**`.

Each package keeps its own version, and `main` keeps the version of its last release. The
repository's tag, `vX.Y.Z`, is the engine's version. A release is one pull request that the release
workflow opens from the fragments (`.github/workflows/release-pull-request.yml`). It moves each
package with fragments to its next version, and leaves the versions of the others as they are. It
raises their requirements on a package it moves. Every release moves
the engine. If only other packages changed, the engine moves by a patch, and its section says
which packages the release holds. When a maintainer merges the release's pull request, the
workflow checks the merge commit and tags it, and the tag publishes the release
(`.github/workflows/release.yml`).

## [0.15.0] - 2026-12-25

### Security

- **Breaking:** The graph renderer requires `phoenix` `~> 1.8 and >= 1.8.18` and `phoenix_live_view` `~> 1.1.36 or >= 1.2.17 and < 2.0.0`, as the dashboard does: Phoenix 1.8.18 limits the memory that decoding a socket message takes (CVE-2026-121807), and LiveView 1.1.36 and 1.2.17 fix four advisories, among them cross-site scripting through `dynamic_tag/1` (CVE-2026-144442). A host runs `mix deps.update phoenix phoenix_live_view`. (EmpoweredHouse/ehos_contract#834)

## [0.14.0] - 2026-12-14

### Added

- The seed's panel lists the events it may record in place of a system, with why, and says that the seed acts only in the seed run. An event's panel says why the seed may record it. `graph.v1.json` gains `seed_records` on an actor and `seed_records_because` on an event. (EmpoweredHouse/ehos_contract#793)

## [0.13.0] - 2026-12-01

### Added

- The panel shows the description of a command, a query, an event, a contract and a process under
  its title, where the document has one, for the engineer and for the business owner. Its line
  breaks stay. The schema in `priv/schema/graph.v1.json` has the new optional key. A reader that
  checks documents against an older copy of the schema refuses a document with a
  description. (EmpoweredHouse/ehos_contract#724)

## [0.12.0] - 2026-11-27

### Added

- The renderer knows the seed actor, `actor_kind: "seed"`. Its panel lists what it may not issue,
  with why, and says that a reaction to an event it wrote is not held to that list. A command's
  panel says whether the seed may issue it. The domain's table of actors shows the seed among the
  systems, not the people. The schema `graph.v1.json` gains the value and the keys `not_seeded`,
  `seed` and `not_seeded_because`. A reader that checks documents against an older copy of the
  schema refuses a document of a domain with a seed (#683).

## [0.11.0] - 2026-11-24

### Changed

- **Breaking:** The package is called `ehos_contract_graph`, no longer `eh_os_contract_graph`: the
  application, the modules `EhosContract.GraphRenderer.*`, and the stylesheet's variables
  `--ehos-contract-graph-*`. A graph document names its format `ehos_contract.graph.v1`, and the
  schema in `priv/schema/` requires it; EHOS reads documents under either name.
  The repository is `EmpoweredHouse/ehos_contract`, so a dependency from git names
  `github: "EmpoweredHouse/ehos_contract"`; GitHub forwards the old address.

## [0.10.0] - 2026-11-22

### Security

- **Breaking:** this package requires Phoenix LiveView `~> 1.1.34 or >= 1.2.14 and < 2.0.0`, not
  `~> 1.1`. Earlier versions let a client skip the `on_mount` hooks of a `live_session`
  (EEF-CVE-2026-126334, GHSA-v4p7-3pm2-wq6c). The graph component mounts no `live_session` of its
  own. The requirement keeps the other screens of your application off a vulnerable version. If your
  lock holds an earlier version, `mix compile` refuses it until you run `mix deps.get`, which moves
  the lock to a fixed version. If another requirement holds the old version, `mix deps.get` fails,
  and `mix deps.tree` shows which requirement (#660).

## [0.9.1] - 2026-11-05

### Changed

- **The README is split into pages by what a reader asks** (#517). The README says what the
  package draws. Three how-tos take the rest, and hexdocs shows them: `docs/explore-a-domain.md`,
  with a diagram of the path that the explorer follows, `docs/draw-a-document.md` and
  `docs/join-applications.md`. The pages now say that a panel of a card opens the next place with a
  button, and that the explorer can also start at `:processes`. They also say that the explorer loads an
  overlay only for a picture that shows the numbers of the log, and that the title of a box with no
  graph document starts with the name of its application. How to build the script and the
  stylesheet is now in `CONTRIBUTING.md`.

## [0.9.0] - 2026-10-29

### Added

- **A box that leads somewhere says so** (#488): the title of a box whose panel offers to open a host's page or a
  picture inside ends in a mark, "›", and shows when it is pointed at or reached by the keyboard; a landscape's
  domain box with nothing on the wire says inside it that it publishes and subscribes to nothing. A view's
  groups gain a `note`, `nil` but for such a box. The canvas calls the host's `link` for each box when it draws
  the picture, not only for a selected one; a `link` that throws or exits, as one that raises, offers nothing for
  that box.
- **A host can open a canvas at an element**: `Canvas` takes `select`, the id of a card, a group or an
  arrow of the view, which it selects over the whole picture, opens the panel of and brings into view, as the
  search's Enter does. It is read when the host gives one other than the last it gave, so rendering again with
  the same leaves what the reader selected since; `nil` lets the host ask for the same again, and an id the
  document does not have yet applies once it has it. `Landscape.box/2` names an application's first box, to
  open a landscape at it.
- **A landscape draws an application no domain document describes** (#487): `Landscape.join/1` takes
  `{application, :none}` for an application the host knows is there but has no document of, and the canvas draws
  it as a dashed, see-through box in the place of its entry, titled "no graph described", empty and with no arrow.
  Its panel says what is not known and offers "Open this application", for which the canvas calls the host's
  `link` with `nil` for the domain; a host that joins no such entry is never called so, and one that does
  answers for a `nil` domain, since the panel offers whatever path its `link` builds. The landscape's `nodes`
  gain an `"application"` list, empty without such entries.

### Changed

- **The explorer has one path, says what each place shows, and no switch of who reads** (#490): the tabs
  "Structure" and "Processes" are gone; the path is the one way through, with the step to the processes beside
  the domain. A line under the path says what the place shows, and where it can be drawn two ways — "Contracts"
  or "Contexts and their relations", "Commands and events" or "Lifecycle" — both stay offered there with the
  chosen one's line. The reader's "Engineering" / "Owner" switch is gone: a host that wants the owner's view
  alone still passes `audience={:owner}`.
- **The panel says the business first, the code folded** (#490): a grant, a scope, a field's stored type, a name
  on the wire, a scenario's data and the other facts of the code are folded under "Technical details" at the top
  of the panel, which stays as the reader left it between selections; while it is open, what the panel says in
  plain words gives way to the same in code. A field with no label keeps its name in code, its only name. With
  `audience={:owner}` the panel has no technical details, as before.
- **The zoom is one control in the picture's corner** (#489): the row of "−", "+", "Readable" and "Whole picture"
  over the canvas is gone; a button over the picture's top right corner opens a menu of "Closer", "Farther",
  "Readable" and "Whole picture", which stays open while it is used and closes on a press elsewhere or Escape.
  The canvas sits in a new `.ehg-stage`, which a host styling the canvas's surroundings may meet.

### Fixed

- **A box with no card no longer grows on each update** (#488): the hook measured such a box at the size its
  last layout gave it, one pixel more each time, and laid the picture out anew whenever the host rendered it
  again; it now measures each at its own size.

## [0.8.0] - 2026-10-26

### Added

- **A value's panel lists the scenarios its invariants refuse** (#458): a command's scenario refused before any
  decision on the invariant of a domain value its data breaks, read from a unit scenario's new, optional
  `rejected_on_value` in `graph.v1`, and a recording refused on one. Each says which invariant is broken, by its
  label for the owner. A command's scenario refused so is never shown as one in which nothing is recorded.
- **A scenario that records an event is drawn** (#430): on the arrow from the actor who may record it, the panel
  says who records which event after which events, and what is appended or the invariant of a domain value the
  recording breaks, by its label for the owner. It reads the `record` group of a `graph.v1` document's
  `scenarios`; a document without it draws as before.

## [0.7.1] - 2026-10-24

### Changed

- **`esbuild` is no longer a host's dependency** (#421). Only `mix assets.build` runs it, in this package's own
  development, and its output is committed.

## [0.7.0] - 2026-10-23

### Changed

- **A domain with nothing on the wire has its box in the landscape** (#412): the `:landscape`
  view draws a box for every domain `EhOsContract.GraphRenderer.Landscape.join/1` is given, where it drew none
  for a domain whose contracts publish and subscribe to nothing. Such a box holds no card and its title says how
  many contracts the domain has ("ledger · ledger · 2 contracts"); its panel offers "Open this domain" as any
  box's does, so a landscape of applications that are not yet joined to one another is no longer empty.

## [0.6.0] - 2026-10-22

### Added

- **A landscape leads to a host's page of each domain** (#404): `EhOsContract.GraphRenderer.Canvas` takes a
  `link`, a function of an application's name, its domain's module and a contract's id (`nil` for the domain)
  answering a path or a URL. In the `:landscape` view, the panel of a domain's box offers "Open this domain"
  and that of a contract in it "Open this contract", a plain link to that address. Without `link`, or where it
  answers `nil`, raises, or answers anything but a path on the host's site or an `http` or `https` URL, the
  panel is as it was.
- **The explorer starts where the host says** (#404): `EhOsContract.GraphRenderer.Explorer` takes `at`,
  `{:contract, id}`, `{:process, id}` or `:processes`, and goes there once the domain's document names it. A
  place the domain does not name, or anything else, starts at the domain, as before.

## [0.5.0] - 2026-10-22

### Added

- **The package carries the schema of the `graph.v1` format it draws**, at
  `EhOsContract.GraphRenderer.schema_path/0`, the same file as the engine's
  `EhOsContract.Graph.Document.schema_path/0`, so a host that checks the documents it is sent no
  longer keeps a copy of its own (#400).

## [0.4.0] - 2026-10-17

### Added

- **The process view draws what a promise waits on through an earlier step** (plan DD, stage OW1, #355): a
  `graph.v1` document's `waits_on` relation is a dotted arrow, with no head, from the event that opens the promise
  to the external system. The promise's panel names the systems it waits on, and the system's panel the promises
  that wait on it; the owner's label of a promise ends with "waiting on" them.

## [0.3.0] - 2026-10-16

### Added

- **The explorer reads the model for the business owner** (plan DD, stage L4, #326): a switch "Engineering /
  Owner" over the canvas, and `audience={:owner}` on `EhOsContract.GraphRenderer.Explorer` to start there
  (`:engineering` by default, as before). `EhOsContract.GraphRenderer.Canvas` takes the same `audience`, and
  `EhOsContract.GraphRenderer.View.build/4` too. For the owner the cards and the panel say each declaration by
  its label, a field by its label alone, a contract by its context's label and a promise by its rule, and leave
  out names and modules in code, the stored type, delivery, idempotency, the keys runs are told by, grants,
  roles, scopes, identities, fields with no label, scenarios' data and the wire between applications. The
  numbers from the log stay.

- **A process's picture shows the stages runs entered out of order** (plan DD, stage O2, #319): a dotted arrow
  in the error look from the later stage's lane back to the earlier one, "entered first", with how many runs,
  from the overlay's `observed.relations.out_of_order`; its panel names the two stages.

## [0.2.0] - 2026-10-16

### Added

- **Several applications joined into one landscape** (plan DD, stage G1, #297):
  `EhOsContract.GraphRenderer.Landscape.join/1` takes `{application, domain_document}` pairs and matches what one
  publishes to what another subscribes to by the name on the wire; `Canvas` draws the result with
  `view={:landscape}`, a box per domain holding its contracts on the wire and saying how many others it has, and a
  card per name between them. A name some document subscribes to and none of the set publishes is drawn as coming
  from outside the set. Two domains of one application are joined as two applications are.

- **A contract's card on the domain's map says its drift** (plan DD, stage G1, #297): "2 never taken, 1 move not
  allowed", from the domain's overlay, in the error colour; nothing where the log found none. An event a
  contract consumes takes the contract that declares it from the document's `declared_in`, and reads it out of
  the sibling event's id only in a document from before it.
- **An explorer of a domain** (plan DD, stage G1, #297): `EhOsContract.GraphRenderer.Explorer` is one canvas
  with two viewpoints, the structure (the domain's system with a switch to its context map, a contract, a unit
  with a switch to its lifecycle) and the processes, a path back up, and the panel's "Open" where a card leads —
  across the viewpoints, from a process's event to its contract. Its documents and overlays come from a loader
  the host implements (`EhOsContract.GraphRenderer.Loader`), called in the background when the reader enters a
  picture, an overlay only where the picture draws it; one that fails is said in place of the picture and loaded
  again when the reader comes back. `Canvas` takes `open`, the component the
  panel's "Open" goes to.
- **A bar over the canvas: search, focus, the log's switch and zoom** (plan DD, stage G1, #297). The search dims
  the cards it does not find and on Enter selects the first one and moves the view to it (`View.matches/2`);
  "Focus on the selection" draws a card or a group with what its relations reach, laid out again
  (`View.around/2`); a switch draws the declaration alone or with what the log says; buttons zoom in and out,
  return to the readable start, or show the whole picture.
- **A picture starts at a readable scale** (plan DD, stage G1, #297): a picture that does not fit the canvas is no
  longer shrunk until its cards cannot be read; it starts at the edge it overflows from, its left or its top, and
  the reader pans, or asks for the whole picture.
- **Cards of their kind, and a legend** (plan DD, stage G1, #297): every card has a badge with its kind's icon and
  name, the client's label, the name in code, which may break after a dot, an underscore or a colon, and a footer
  saying where the element lives when the picture does not: the contract that declares an event of a process, the
  sibling contract an event is consumed from, or another application it is received from. Each kind has a colour
  in Event Storming's families, a process's among them, on the design system's surfaces, in a dark and a light
  theme. Under the canvas, a legend lists the kinds, the cards drawn other than their kind (an event that ends a
  run, a final status) and the looks of the arrows the view draws, each look said in words to a screen reader
  (`View.legend/1`).
- **A unit that records only is marked** (plan DD, stage C1, #304): when the document says `records_only`, the
  unit's card and its box say "records only" beside its kind, and its panel says "Records only: no command it
  takes can be refused."
- **A process module's picture** (plan DD, stage P2e, #220): the view `:process` draws a process module's
  `graph.v1` document top to bottom — the process, with what one run is and its deadline, and the actor
  accountable for it; its stages as boxes in their order, each after the one before; in each, the events it
  includes, each naming the contract that declares it, those that end a run in green; each promise a heavy arrow
  from the event that opens it to the one that keeps it, with its window, and a dotted one to the event that keeps
  it the other way; and the external systems the events rest on, whose outage suspends a promise, hung off them
  by a dotted line. With the process's overlay, the process card counts its runs, each event how often it happened
  (×0 included), and a promise's arrow its verdicts — "3 kept, 1 broken, 2 pending", in the
  error colour when a run broke it. A promise the owner has yet to confirm, which no run is judged against, reads
  "unconfirmed", with or without an overlay. The panels say a process's run, deadline, accountable actor, contracts, stages, promises and runs; a
  stage's place and events; a promise's window, events and verdicts; and an event's contract and stage, its fields
  being in the contract's own document.
- **The system view draws a domain's process modules** (plan DD, stage P2e, #220): a card for each, a dotted
  "includes" arrow to each contract whose events it includes, the actor accountable for it, and its runs from the
  domain's overlay. A process's panel names its module and the contracts it includes, and a contract's the
  processes that include its events.
- **A contract keeping the number of a sibling's unit, drawn** (plan DD, stage L3, #286). The system view draws a
  dotted arrow from the sibling to the contract keeping its unit's number, "number of visit", the way the number
  travels, as a consumed event's arrow does; its panel says which units, and a contract's panel lists the units
  whose numbers it keeps ("Keeps the number of") and the contracts keeping its units' ("Its units' numbers are
  kept by"). It reads the domain document's `refers_to` relations, which the engine writes from this release.

### Changed

- **Breaking:** a card of the `:process` view names the contract that declares its event in `foot`, a new key of a
  view's node, rather than in `lines` (plan DD, stage G1, #297). A host reading `View.build/3`'s nodes reads it there.
- **Breaking:** the custom properties `--eh-os-contract-graph-fill` and `--eh-os-contract-graph-stroke` are gone
  (plan DD, stage G1, #297). A card is drawn on the host's surface in its kind's hue,
  `--eh-os-contract-graph-hue`, taken from the palette's properties on `.ehg` (`--eh-os-contract-graph-event`,
  `--eh-os-contract-graph-command`, …, one set for each theme); a host that recoloured a kind overrides those
  instead. Its ink is the host's `--text-primary`, no longer black.

### Removed

- **Breaking:** the view `:declared`, a contract's process (plan DD, stage P2e, #220). A contract declares no
  process since the engine's #221, so the view was always empty; draw a process module's document with `:process`
  instead. A contract's full graph no longer draws an event because a process includes it, and the system view's
  contract card no longer names a process, both of which only a contract's own process gave.

## [0.1.0] - 2026-10-11

### Added

- **The first version: a `graph.v1` document drawn in a LiveView** (plan E13, #217). It does not depend on the
  engine: a document is plain data, the same from `EhOsContract.Graph.Document` as from `GET <mount>/graph/…`
  decoded.
  - `EhOsContract.GraphRenderer.Canvas` draws a document and, optionally, its overlay: every node a card and every
    relation a label, rendered in HEEx, laid out by the `EhOsContractGraph` hook with dagre, the arrows drawn in
    SVG, pan and zoom with d3-zoom. `view` picks the picture — `:contract`, `:declared`, `{:unit, id}`,
    `{:lifecycle, id}`, `:context_map`, `:system`, the six the engine drew as Mermaid, with their words and lines —
    or `:all`, every node and relation; `EhOsContract.GraphRenderer.View.views/1` lists those a document has. An
    overlay of another version of the document is not drawn.
  - A click on a card, a group's title, a label or an arrow selects it and opens a panel that says what it is, from
    the document alone: a command's fields, who may issue it and the grant EHOS gives, what its decision reads
    and the one person who may issue it; an event's fields, who records it, where it comes from, whether it ends
    the run; a reaction's triggers, commands, timers, rules, delivery and idempotency; a query's parameters and
    answers; a context's terms with their word in code; an actor's role and what it may do; the scenarios behind an
    arrow, with their data, the person, the rows read and when each given happened. A field reads the same
    everywhere. The panel is a sidebar at the right of the window, lying over the page, its width set by
    dragging its edge and kept by the browser.
  - `EhOsContract.GraphRenderer.Actors` lists a domain's actors as a table, people and systems apart, a row
    selecting one in a canvas.
  - The script is an ES module and the stylesheet a plain file under `priv/static/`, built by esbuild and
    committed; nothing in them needs more than `default-src 'self'`. `NOTICE` names dagre, graphlib and d3,
    which the script carries.
  - Only `GraphRenderer`, `Canvas`, `Actors` and `View` are published; `mix check` holds their docs with
    `--warnings-as-errors` and a doc coverage test.
