# Roadmap

Where the library stands and what comes next. Each stage is a GitHub issue that holds its scope, its decisions
with the options they beat, its review and its pull requests; this file holds only the status and a link
(`CONTRIBUTING.md`, "Where the work is recorded").

☐ not started · ◐ in progress · ☑ in `main` · ✕ dropped

## Where things stand (20 December 2026)

Applications install the packages from git, at a tag of this repository. The packages on Hex and
version 1.0 come next. Until 1.0, a minor
version can break an application, and the changelog of each package tells how to upgrade.

- **Released:** v0.23.0 (14 December), the seed of sample data acts only in the seed run (#793).
  The domain's `:seed` actor can record the events of an inbound external system that its
  `records:` names, with the reason for each, and dispatch refuses the seed outside the seed run.
  The engine and `ehos_contract_auth` move to 0.23.0, `ehos_contract_web` to 0.18.0 and the graph
  renderer to 0.14.0. **A host must act:** allow the seed with
  `config :ehos_contract, allow_seed: true` in `config/dev.exs` and `config/test.exs` only. Do not
  set it in production. Make sure that the EHOS of the installation marks its seed run.
  The changelog of the engine gives the details.
- **Released before:** v0.22.0 (4 December), the log records which client made each call and who
  acted for the subject (#768). The storage of the engine moves to version 8 and that of
  `ehos_contract_auth` to version 5: add both migrations before you deploy. v0.21.0 (2 December)
  put the assistant document in the bundle `ehos.bundle/v3` (#733), and v0.20.0 let a contract say
  what it opens to an AI assistant (#713).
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
dashboard's asset build needs no private dependency (done: ehos-tools is public), and CI builds each package as
Hex would and runs the suite on the oldest and newest supported Elixir and OTP.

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
| Read models handed to EHOS's reader | An application marks which of its read models leave and what of them stays, cannot compile a marked one with free text nobody decided about, writes the document that says what leaves, and serves complete read models to EHOS's recipient, as rows or as documents (label `ei`) | #808 | ◐ |

## Earlier programmes

- **DD, "domain-driven design checked by code"** (5–18 October 2026): seven waves, in which each rule of the
  model that can be written down got something that checks it. Done but for #287; its stages are the issues
  labelled [`dd`](https://github.com/EmpoweredHouse/ehos_contract/issues?q=label%3Add), by wave (`wave-0` …
  `wave-6`), released from v0.3.0 to v0.7.0.
- **Before DD** (August to early October 2026): the engine, the second contract language (`docs/adr/contract-v2.md`),
  the dashboard, the credential verifier and the graph renderer. Their record is `docs/adr/`, the packages'
  changelogs and the closed issues.
