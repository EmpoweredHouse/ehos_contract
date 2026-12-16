# Roadmap

Where the library stands and what comes next. Each stage is a GitHub issue that holds its scope, its decisions
with the options they beat, its review and its pull requests; this file holds only the status and a link
(`CONTRIBUTING.md`, "Where the work is recorded").

☐ not started · ◐ in progress · ☑ in `main` · ✕ dropped

## Where things stand (2 December 2026)

- **Released:** v0.21.0, the assistant document in the bundle (#733). `mix ehos_contract.bundle`
  writes the bundle format `ehos.bundle/v3`, with the application's assistant document as a fourth
  file, `ehos.assistant.json`. The bundle also holds the graph documents and the assistant document
  of the manifest's domain only (#734). `ehos_contract_auth` moves to 0.21.0. The engine moves to
  0.21.0: the schema of `ehos.assistant/v1` refuses a name given twice in a `required` list or an
  `enum`, and an empty `enum` (#738). `ehos_contract_web` stays at 0.16.0, and its requirement of
  the engine is `~> 0.21.0`. The graph renderer stays at 0.13.0. **A host must act:** EHOS takes the bundle only when it reads `ehos.bundle/v3`, so make
  sure that the EHOS of the installation reads it before you deploy with this version. Install the
  packages from git at the tag `v0.21.0`.
- **Released before:** v0.20.0, what a contract opens to an AI assistant (#713): a contract and its domain
  say which commands, queries and recorded events an assistant sees, with guidance and
  confirmation, and `mix ehos_contract.assistant` writes the `ehos.assistant/v1` document; a
  declaration's `description:`, which the pages and `graph.v1` show (#714, #724); and a notice of
  the check when nothing is open (#718). The engine 0.20.0, `ehos_contract_web` 0.16.0 and the
  graph renderer 0.13.0 move together. `ehos_contract_auth` stays at 0.20.0, which at the tag
  `v0.20.0` requires the engine `~> 0.20.0`: install the packages from git at the tag, which gives
  the right pair. A host acts on nothing:
  every capability stays hidden until a contract or its domain opens it. The plugin
  `ehos-contract` is at 0.18.1. Applications install them from git, at
  `EmpoweredHouse/ehos_contract`.
- **Public since 26 November 2026.** Its GitHub settings are made: private vulnerability reporting, secret
  scanning with push protection, Dependabot, Discussions, and a protected `main` (#678).
- **Now:** the rest of the publication programme, which makes the packages installable from Hex. PB6 is in
  progress (#421). Of PB7 are left: reported content sent to the maintainers, actions pinned by SHA, and
  the packages on Hex.
- **Open questions for the maintainers:**
  - the library's name before its first Hex release, since a name on Hex is permanent;
  - whether `ehos_contract_auth` is published under the library's name;
  - whether the design record keeps the people it names and its links into private repositories (#379);
  - whether the graph's overlays, which read the whole log on each request, get a default window or a cache
    (raised in the review of #311).

## The publication programme (from 18 October 2026)

Issues labelled [`publication`](https://github.com/EmpoweredHouse/ehos_contract/issues?q=label%3Apublication).

| Stage | What | Issue | Status |
| --- | --- | --- | --- |
| PB1 | The sandbox host owns its database connection and test helpers | #366 | ☑ #367 |
| PB2 | Invented case studies (library loans, subscription billing, order fulfilment) cover what only client material tested | #369 | ☑ #370, #372, #373, #374 |
| PB3 | English in the packages, their tests and the skills; no client named in published docs | #375 | ☑ #376, #378, #380–#384 |
| PB4 | The client material moves to a private repository | #386 | ☑ #387, #388 |
| PB4b | The sandbox fills its development log with drift on the invented case studies | #389 | ☑ #390 |
| PB5 | The repository reads for someone outside the team | #393 | ☑ #394, #395, #396 |
| PB6 | Hex readiness: dependencies by version, `esbuild` dev-only, Spark's range, `hex.build` and an Elixir/OTP matrix in CI | #421 | ◐ |
| PB6b | The library is named `ehos_contract`, like the rest of the EHOS family: packages, modules, tasks, storage and repository | #428 | ☑ #673, #674, #675 |
| PB7 | Publication: the scan, GitHub settings, Hex | — | ◐ #678 |

**PB6.** The packages' `mix.exs` stop depending on each other by `path:` or `git:` when published, the
dashboard's asset build stops needing a private dependency, and CI builds each package as Hex would and runs the
suite on the oldest and newest supported Elixir and OTP.

**PB7.** A secret scan of the final tree; the repository's GitHub settings, among them private vulnerability
reporting (`SECURITY.md` relies on it), reported content sent to the maintainers (Moderation options →
Reported content, which `CODE_OF_CONDUCT.md` relies on) and actions pinned by SHA; the open issues that describe a security
weakness triaged before they become public; then the packages on Hex in dependency order, and the
applications moved to them.

## Stages outside a programme

| Stage | What | Issue | Status |
| --- | --- | --- | --- |
| Docs by the writing rules | Each hand-written page rewritten by `ehos-dev:voice` and `ehos-dev:diagrams`, `contract.md` first | #517 | ☑ #523, #532, #535, #538, #540, #545, #546, #554, #556, #564, #574, #577, #585, #588, #590 |
| What a contract opens to an AI assistant | A contract and its domain say which commands, queries and recordings an assistant sees, with guidance and confirmation, and a task writes it down for the platform (label `assistants`) | #713 | ☑ #716, #720, #721, #722, #723, #725; released in v0.20.0 |
| Read models handed to EHOS's reader | An application marks what of its read models stays, cannot compile with free text nobody decided about, writes the document that says what leaves, and serves complete read models to EHOS's recipient, as rows or as documents (label `ei`) | #808 | ◐ |

## Earlier programmes

- **DD, "domain-driven design checked by code"** (5–18 October 2026): seven waves, in which each rule of the
  model that can be written down got something that checks it. Done but for #287; its stages are the issues
  labelled [`dd`](https://github.com/EmpoweredHouse/ehos_contract/issues?q=label%3Add), by wave (`wave-0` …
  `wave-6`), released from v0.3.0 to v0.7.0.
- **Before DD** (August to early October 2026): the engine, the second contract language (`docs/adr/contract-v2.md`),
  the dashboard, the credential verifier and the graph renderer. Their record is `docs/adr/`, the packages'
  changelogs and the closed issues.
