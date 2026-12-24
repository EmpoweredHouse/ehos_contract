# ehos_contract — the library's repository

This file is for Claude Code, which reads it in every session opened here: for a maintainer, and
for anyone who contributes with an assistant. A person starts from `CONTRIBUTING.md`, "Your first
contribution".

This is the repository of the `ehos_contract` library: a contract of a business process, and two things built
on it — dispatching events for an event-driven application, and checking whether what happened matches what the
contract says. Other repositories install its packages from git (`sparse:`), later from Hex.

| Directory | What |
| --- | --- |
| `packages/ehos_contract/` | **the library**: the contract DSL, dispatch, the log, conformance, `docs/contract.md`, `docs/refusals.md` |
| `packages/ehos_contract_web/` | the mountable dashboard |
| `packages/ehos_contract_auth/` | verifying EHOS credentials, keys from JWKS (what to configure: its `docs/configuration.md`) |
| `packages/ehos_contract_graph/` | the graph renderer: a `graph.v1` document drawn in a LiveView, without the engine (plan E13b) |
| `sandbox/` | the development host `:ehos_contract_host` and the test material: three invented case studies, lending, billing and fulfilment |
| `docs/` | the design record (`docs/adr/`) |
| `plugins/ehos-contract/`, `.claude-plugin/` | the `ehos-contract` Claude Code plugin and the marketplace that publishes it: the skills for writing contracts that applications use |

Each of the five is its own Mix project. The packages build and test on their own, without `sandbox/`, and that
is a property we keep: `sandbox/` is the library's first consumer, not part of it.

**This repository also maintains the skills applications write contracts with.** It is a Claude Code
marketplace, and its plugin `ehos-contract` (`plugins/ehos-contract/`) carries the skills an application built on
EHOS uses: `module-boundary-check`, `contract-distillation`, `add-event`, `change-contract`, `write-decider` and
`write-reaction`, linked from `.claude/skills/` for work here. Applications enable it at the tag of its release,
and `ehos_app`'s template is to do that for every project it generates, so keeping these skills true to the
engine is this repository's job, as its docs are: a change to the engine that changes how a contract is
written, decided or changed updates the skill that says so, in the same pull request. A skill there is read in
an application, so it names no path of this repository its "In an application" paragraph does not map, and a
change to one raises the plugin's version (`CONTRIBUTING.md`, "Changelogs and releases"). `review-pr` and
`write-docs` are this repository's alone, in `.claude/skills/`.

**`sandbox/` is not a product.** The library is. Its three case studies, `Lending` (`sandbox/lib/lending/`),
`Billing` (`sandbox/lib/billing/`) and `Fulfilment` (`sandbox/lib/fulfilment/`), are **test material**,
invented, and each says so in its first line: each has a domain, contracts and implementations that decide and
react, so that dispatch and the report have something to check on material anyone may read. What writing a
contract teaches goes into the library's work, and a contract that cannot be written is a **better** result than
one written beside the material. `Billing` is the sandbox's one publishing application, which the credential
verifier's audience and `ehos.yaml` name. `mix sandbox.traffic` fills a development log with weeks of their runs,
drift included, so the dashboard has something to show (its moduledoc says what, and on which database). Another
invented domain, `UniversalityGate`, lives in
`packages/ehos_contract/test/support/` and says so in its first line.

The clients' material the library was first developed against, and a test set copied from it for drawing the
graph, left for a private repository of the maintainers in the publication programme's PB4 (#386). It runs
there as a host of its own on these packages, fetched from git; nothing of it comes back here.

Until 23 September the package was called `pns` (`PNS.*`, host `:pns_prototype`, tables `pns_*`), and until 24
November `eh_os_contract` (`EhOsContract.*`, host `:eh_os_contract_host`, tables `eh_os_contract_*`, #428).
Everything in the code has today's name; the old ones remain in `docs/adr/`, in the changelogs' released sections
and in the archived working plan, where `PNS.X` and `EhOsContract.X` mean today's `EhosContract.X`. Three strings
keep `eh_os_contract` on purpose, because databases hold them: the SQL of migrations V01–V06 (engine) and V01–V03
(credentials), which databases ran and V07 and V04 rename after; the append lock's class; and what a subject's
data key is bound to when wrapped. The repository was `EmpoweredHouse/eh-os-contract` before it was renamed to
`EmpoweredHouse/ehos_contract`, and GitHub forwards the old address.

## Before you change anything

| What | Where |
| --- | --- |
| How work is planned, recorded and reviewed, for a person and an assistant alike: where each thing lives, from an idea to `main`, how to follow a line of code back to its reason | [`CONTRIBUTING.md`](CONTRIBUTING.md) |
| The programmes, their stages and **their status** | [`ROADMAP.md`](ROADMAP.md) |
| A stage's scope, decisions, review and pull requests | its GitHub issue (labels `publication`; `dd`, `wave-<n>` before it); how to run a stage through one: `CONTRIBUTING.md`, "From an idea to `main`", and the maintainers' `ehos-dev:stage-issue` skill |
| How a stage starts and a programme closes | `ehos-core:plan` names a stage's outcome, its judge and what is expected, in its issue; `ehos-core:retro` looks back when a programme closes and sends each lesson to its owner (`CONTRIBUTING.md`, "From an idea to `main`") |
| What this repository is | [`README.md`](README.md) |
| The layout, the gate, the development host | [`CONTRIBUTING.md`](CONTRIBUTING.md), "What does each directory hold?", "Run the gate" and "Run the development host and the dashboard" |
| **How to write a domain and a contract** | [`packages/ehos_contract/docs/contract.md`](packages/ehos_contract/docs/contract.md) |
| What will not compile: every refusal with its code | [`packages/ehos_contract/docs/refusals.md`](packages/ehos_contract/docs/refusals.md) |
| Every key of both DSLs: type, required or optional, default (generated) | [`packages/ehos_contract/docs/dsl/`](packages/ehos_contract/docs/dsl) |
| Every rule of `mix ehos_contract.check` (generated) | [`packages/ehos_contract/docs/rules.md`](packages/ehos_contract/docs/rules.md) |
| What to write and run when you add something, so the docs stay true | [`packages/ehos_contract/MAINTAINING-DOCS.md`](packages/ehos_contract/MAINTAINING-DOCS.md) |
| The initial assumptions and decisions, the `§N` code comments cite | [`docs/adr/architecture.md`](docs/adr/architecture.md) |
| The contract language v2, its rules and shapes | [`docs/adr/contract-v2.md`](docs/adr/contract-v2.md) |
| Code shapes, schemas, pitfalls, libraries: the `notes §N` comments cite | [`docs/adr/technology-notes.md`](docs/adr/technology-notes.md) |
| What each decision beat, rejected alternatives | [`docs/adr/design-rationale.md`](docs/adr/design-rationale.md) |

Read `ROADMAP.md`'s "Where things stand", then the issue of the stage you work on. The working plan the
maintainers kept until 20 October 2026 is archived outside this repository; the issues carry what it decided.

**`docs/adr/` holds assumptions, and is deliberately behind the code.** When `docs/adr/` and a stage's issue
differ, the issue is newer. Where a correction goes:

- **An implementation detail**: `docs/adr/technology-notes.md`, in place, in one commit.
- **What writing the code taught about a stage**: its issue. `ROADMAP.md` changes only its status.
- **An assumption that turned out wrong, or a rule of the contract a stage changes**: a **dated amendment** in
  `docs/adr/`, never a silent rewrite, ending with the link to the stage's issue. These files are worth keeping
  only because they can be compared with what actually happened; rewritten to match today's code, they measure
  nothing. Twice an assumption proved wrong while writing the code, and both times the fix belonged in
  `docs/adr/`, not in a comment working around it.

## What the library is, and is not

An application describes its business as two kinds of Elixir module, in the manner of ESDM: a **domain** — its
words and their definitions, contexts and how they relate, actors, values, the external systems it depends
on — and **contracts**, each in one context and, until the DD programme's wave 2 changes it, describing one
process: the units that decide (aggregates, boundaries), their
commands, events, invariants and lifecycles, what reacts to the events, what is read, the process they belong
to, its promises, and scenarios. Both are Spark DSLs; what is wrong with them fails the compile, with a code
and a message (`docs/refusals.md`). Everything the library does reads those modules.

**`packages/ehos_contract`, the engine:**

- **Dispatch and the log.** `EhosContract.dispatch/3` asks whether the actor may issue the command (an
  `EhosContract.Authorizer`), checks its fields, reads the unit's history from the engine's own event log
  (Postgres), lets the implementation decide, and appends only what the contract declares. A unit's state is
  its events, folded. Personal fields are encrypted per subject, and erasing a subject destroys its key
  (crypto-shredding, `EhosContract.Vault`). A field the host must supply rather than the caller comes from an
  `EhosContract.Supplier`.
- **Reactions and read models.** Policies, process managers with timers and effects (the reactions), and read
  models, run inside the dispatch's transaction (`:in_transaction`) or after it (`:at_least_once`: an ordered
  subscription to the log, or an Oban job inserted in the same transaction). A policy or a read model that
  takes another context's event has to say which.
- **Between applications.** An event leaves only through `publish`: a relay reads the log and hands it to an
  `EhosContract.Bus`. One arrives in an inbox that only a policy takes, never in the receiver's log. The library
  ships `Bus.Local`, for tests and a single node; transport adapters (JetStream, EHOS's relay) are EHOS's, and
  the library depends on no broker.
- **The door from outside.** Raw data with a credential enters through `EhosContract.call/3`, and over HTTP
  through `EhosContract.Plug` on top of it. The contract also generates OpenAPI and AsyncAPI documents and an
  exported model. EHOS's reader takes the read models that `ei:` lets leave through one query the engine serves
  for every application, `ehos_export`, and `mix ehos_contract.ei_export` writes what of them leaves.
- **Tests from the contract.** Scenarios run as tests (`EhosContract.ScenarioCase`) against the same rules
  dispatch applies.
- **Conformance.** It answers one question:

  > Does the deployed code do what the defined process says?

  The report and the dashboard ask **four questions and no more**: which declared paths were never taken,
  which transitions were not declared, which promises are broken, and which version of the contract is
  deployed and since when.
- **What an AI assistant may do.** A contract opens its commands, queries and recorded events to an assistant by
  implementing `EhosContract.Assistant`, and its domain may give the default for its contracts; without either,
  everything stays hidden. `mix ehos_contract.assistant` writes the `ehos.assistant/v1` document for the platform;
  `mix ehos_contract.bundle` (in `ehos_contract_auth`) carries it as `ehos.assistant.json`, in the
  bundle format EHOS defines, `ehos.bundle/v3`.
- **Tasks:** `check` (the rules a compiler cannot hold: errors, warnings and notices), `report`, `graph`, `pages`, `glossary`,
  `view`, `subscriptions`, `rewrap`, `schema` (every event's fields by version in the host's `ehos_contract.lock`,
  and a recorded version whose fields changed refused), `assistant` (what the application opens to an AI assistant),
  `ei_export` (what of its read models EHOS's reader takes).

**`packages/ehos_contract_web`** is a dashboard a host mounts: each contract's conformance and its graph, and a
JSON API with the model, the conformance and the OpenAPI and AsyncAPI documents. The host decides who may see it
(`EhosContract.Web.Resolver`).

**`packages/ehos_contract_auth`** connects an application to EHOS, the platform that hosts it: it verifies the
credentials EHOS issues against keys kept in the application's database (and is the `Authorizer` for them),
signs a person in to the application's pages through EHOS's own sign-in, and writes the application manifest
EHOS deploys from (`mix ehos_contract.manifest`). The engine does not depend on it.

Everything else has an owner: performance is GCP's, errors are Datadog's, **the state of the business is the
client application's**. The library keeps the client's read models and queries — their state, declared in the
contract — but the dashboard does not show them; it shows conformance. Once it answers "which company has no
open July", it becomes a second, worse screen of the client's application.

## The gate

```bash
docker compose up -d && cd sandbox && mix ecto.setup && mix check
```

`mix check` in `sandbox/` runs `format --check-formatted`, `compile --force --warnings-as-errors`,
`ehos_contract.check`, `ehos_contract.schema --check` (against `sandbox/ehos_contract.lock`) and the sandbox's
tests, then `mix check` of each package in its own invocation:
`packages/ehos_contract` (with `ehos_contract.docs --check` and `ehos_contract.rules --check`, which hold the
generated pages — the DSL reference in `docs/dsl/`, the configuration, the rule catalogue in `docs/rules.md`, and the
generated regions of the prose pages — to the code; `test/docs_test.exs`, which holds the examples and the refusal
table of `docs/refusals.md` to it, and what a prose page says it covers (`<!-- covers: … -->`,
`EhosContract.Docs.Prose`) to the entities, keys and rules that exist; `docs
--warnings-as-errors`, which fails on a reference in a doc to a missing or hidden function of an existing module, a
hidden module, a module outside `lib/`, or a missing page (not to a module that does not exist at all); and
`test/doc_coverage_test.exs`, which fails on a public function of `lib/` with no `@doc` or `@spec`), then
`ehos_diagrams.gen --check` in `packages/ehos_contract`, `packages/ehos_contract_auth` and
`packages/ehos_contract_graph` under `:dev`, which
holds the diagrams in `docs/img/` to their sources in `docs/diagrams/` (only where `mix deps.get` fetched the
`:dev` dependencies from ehos-tools; without them the gate
says it did not check them, and CI's `diagrams` job does), then
`packages/ehos_contract_web`,
`packages/ehos_contract_auth` and `packages/ehos_contract_graph` (each with its own `docs --warnings-as-errors`
and `test/doc_coverage_test.exs`). **It has to pass.** Separate invocations, not an umbrella, so that each package
stands alone; the gate lives in `sandbox/` because only it sees every project. `--warnings-as-errors` is
required: `boundary` reports violations as warnings, so without it the boundaries are documentation. Postgres
listens on **5433**.

**Do not pipe the gate into `tail` before a commit.** `mix check | tail -4 && git commit` checks the exit code
of `tail`, which is always zero, so the commit goes in on red while you see four lines and not the failure
count. It happened on 6 August: 24 failures committed. To shorten the output:

```bash
out=$(mix check 2>&1); rc=$?; echo "$out" | tail -4; echo "EXIT=$rc"
```

**The format is the one written by the newest Elixir that CI runs**: the `newest` pair of
`.github/workflows/ci.yml`'s matrix, pinned to its patch there. CI's `check (newest)` job runs
`format --check-formatted` with it, and `check (oldest)` runs `mix format` before its gate and commits nothing.
Another Elixir formats a few lines differently, so with one the gate fails on files no one changed: run the gate
with the version that matrix names. Renovate's pull request that moves the pin runs no `mix`; a maintainer runs
`MIX_ENV=test mix format` in `sandbox/` and in each package with the new version and pushes what it changes to that
pull request. Renovate then stops updating that branch, so a newer patch waits for the next pull request.

**`mix run` with `MIX_ENV=test` writes outside the Ecto sandbox** (the test transaction, not the `sandbox/`
directory). The Ecto sandbox covers tests, not Mix tasks, so one `MIX_ENV=test mix run -e '...'` leaves rows in
the test database **for good** and breaks everything that counts records afterwards — the same trap
`EhosContract.Deployment.record!` sets at boot. Look at anything with `MIX_ENV=dev`; if you fall in,
`MIX_ENV=test mix ecto.drop && MIX_ENV=test mix ecto.create && MIX_ENV=test mix ecto.migrate` recovers — the
environment on each command, since an assignment in front of one applies to that one only.

**The Postgres databases are shared by every worktree**: their names are fixed (`ehos_contract_host_test`,
`…_dev`, `ehos_contract_test`, …). Two traps follow, both from 4 October:

- **`too_many_connections`.** The gate next to someone else's `phx.server` or tests fails on connections, not on
  code (`AppendLockTest`, `SchemaTest`). Do not retry in a loop: stop your own dev server, wait until
  `lsof -nP -iTCP:5433 | awk 'NR>1 && $1 ~ /beam/' | wc -l` is below about 10, and run the gate once.
- **A migration on an unmerged branch changes the test database for everyone.** After the gate on a branch with
  a migration `main` does not have, restore the schema (`psql` in the container: undo the change and delete its
  row from `schema_migrations`), or tell the user.

## Language

**Everything in this repository and on GitHub is in English**: code, comments, docs, `ROADMAP.md`,
commit messages, issues, pull requests. A conversation with an assistant may be in another language (the
maintainers' is often Polish); what we leave behind is English, because the project is international.

The one exception is **text the client reads in sentences, inside strings**: the `label` and `source` of
declarations in a domain and a contract, a term, its `definition`, `avoid` and `translation`, the `where` prose
of `consults`, scenario descriptions, task names, a notification's subject. An application writes those in
its client's language; this repository's case studies are English, and the few non-English strings left in
the packages' tests are there on purpose, to test a second language and non-ASCII text. Never a non-English
comment, doc or name. The engine writes its own sentences in English; a client's labels appear in its output as the
client wrote them.

History is not rewritten: the first twelve commit messages stay in Polish.

Polish text in strings has its own pitfalls, each of which has already cost a broken build or a false "done":

- **The Polish closing quote is `”` (U+201D), not `"`.** An ASCII `"` inside a string ends it, and the compiler
  reports an unexpected token at the **opening** `„`, a few characters before the real cause.
- **A regex over client text always takes the `u` flag.** Without it `\R`, `\s` and `\w` read bytes, and Polish
  has meaningful bytes in UTF-8: `~r/\R/` matches `0x85`, the second byte of "ą". Test client text with a Polish
  label that has an "ą".
- **With the `u` flag, `\d` is any Unicode digit.** Write an ASCII format — a KSeF number, a NIP, a date — as
  `[0-9]`.
- **Write files with `encoding: :unicode`.** Erlang keeps stdout in latin1 when it is not a terminal and mangles
  every Polish character.
- **Grepping for `[ąćęłńóśźż]` does not find all Polish.** Much of it has no diacritics; check the words too.

## Conventions that are easy to break

- **`boundary`: process modules are siblings, not a hierarchy.** Reaching another's tables needs an explicit
  `deps`.
- **Implementations point at the contract, never the other way** (`use Contract, aggregate: :x`). A contract
  naming its code would depend on it at compile time while the code depends on the contract, so every change to
  the code would recompile the contract and everything after it. For the same reason a contract names its domain
  through `domain:` without a compile dependency, and a Mix compiler checks the links between them.
- **Checks in the macro body, not in `quote`.** That creates the compile dependency and makes an error point at
  the implementation, not at the library.
- **Events and commands are literals.** `emit/1` and `issue/1` take struct literals, because that decides
  whether the static graph is a fact or a guess.
- **Public functions in `packages/*/lib/` have `@doc` and `@spec`**, and a doc is written for a host reading it
  on hexdocs, not for the team: its meaning, an example, what it refuses, and no stage or `§` codes. Without
  them the package has no documentation and `dialyzer` nothing to check. How: the
  [`write-docs`](.claude/skills/write-docs/SKILL.md) skill. Each package's gate holds the mechanics
  (`test/doc_coverage_test.exs`, `docs --warnings-as-errors`).
- **Text a person reads is technical documentation, not narrative**: a page in a package's `docs/`, a README, a
  guide, a message a host or a user sees; not `docs/adr/`. Its sentences, words and diagrams follow the
  `ehos-dev:voice` and `ehos-dev:diagrams` skills, from the `ehos-dev` plugin the maintainers enable
  (`CONTRIBUTING.md`, "Working with Claude Code"); without the plugin, say so to the user. Load `diagram-design`
  only through `ehos-dev:diagrams`, and never run its commands.
- **How code and tests are written here** is this section. The `ehos-dev:elixir` skill reads it first, and it wins
  where the skill differs. Code written before one of the skill's rules is not changed in passing: the engine is
  configured through the application environment, and its tests set it with `Application.put_env`.
- **A code never stands alone in prose.** In `ROADMAP.md`, `docs/adr/`, a pull request or a commit, the meaning
  comes first and the code in parentheses: "a reaction to another context's event that leaves delivery out
  (X10)". An issue's "In short" section carries no codes at all; its technical detail follows the same rule
  as the rest. Compiler messages and tests keep their codes; the message says the
  meaning beside it.
- **A pull request says what it belongs to**: `Closes #N`, `Part of #N` or `No issue: <why>` (the template;
  `.github/workflows/pr-links-issue.yml` checks it). A stage's commits end with `Part of #N`, its branch is
  `dd/<issue>-<words>`, and a code comment citing a stage cites its issue: `plan DD, ID1 (#165)`
  (`CONTRIBUTING.md`).
- **A change a host can see adds a changie fragment for its package in its own pull request** (`changie new`,
  into `.changes/unreleased/`, as the `ehos-dev:changelog` skill says), answering "Breaking" when a host has
  to act on it and "Moves a verdict" when it can move a verdict of the engine's. Otherwise the description
  says why on a line `No changelog: <why>`; `.github/workflows/changelog.yml` fails a pull request that has
  neither, unless the release App opened it from a `release/` branch of this repository: that pull request
  skips the fragment check for every package. The check also fails a pull request that edits a `CHANGELOG.md`,
  a package's notes in `.changes/<package>/` or a package's version, except the release App's, for the
  packages it releases. `CONTRIBUTING.md` names an exception for a pull request that changes the changelogs'
  shared header. What a host sees is a package's public API, its Mix tasks, what it writes, what it verifies
  and what the dashboard reports. `main` keeps each package's last released version, with no `-dev`. A release
  is one pull request that ehos-tools' release workflow opens (`.github/workflows/release-pull-request.yml`);
  the maintainers start and merge it with the `ehos-dev:release` skill (`CONTRIBUTING.md`, "Changelogs and
  releases").
- **Do not rely on word splitting in shell scripts.** The shell is zsh, which does **not** split unquoted
  expansions: `for x in $LIST` runs once with the whole list as one argument. Once that handed `git cherry-pick`
  seven SHAs as one argument, and the `git commit --amend` after it rewrote the wrong commit. Loop over SHAs
  explicitly or through arrays.

## A person is the gate, so readability is a requirement

Code goes in as a pull request and a person verifies it. Two things follow when generating it:

1. **A reviewer's attention goes where the variance is**: to the functions that decide. The skeleton,
   migrations and boundaries are deterministic and are reviewed once per pattern, not once per occurrence.
2. **A small diff.** A pull request that cannot be read with attention is not reviewed, only approved. That is a
   functional limit, not a matter of style.

## What we do not build

- **A project generator** (`mix ehos_contract.new`): not before something has been copied by a second client.
- **Real integrations in the test material**: a behaviour and a fake. A real registry or mail server is a
  client's domain cost and teaches the library nothing.
- **Identity**: accounts, roles, sign-in and sign-out screens, an identity provider. EHOS owns them. The engine
  knows an actor only as an opaque subject with the capabilities its verified credential grants; roles are the
  contract's actors. `ehos_contract_auth` verifies EHOS's credentials and hands a person to EHOS to sign in; it
  shows no sign-in screen of its own.
- **A message broker or its adapters**: EHOS's. The library defines `EhosContract.Bus` and ships only the local
  one.
- **An API layer of its own** (REST or GraphQL) beyond the generated documents and the `call/3` door, which also
  serves EHOS's reader the read models `ei:` lets leave (`ehos_export`, `EhosContract.EiExport`).
- **Alerts, operational views, metrics.**
- **Anything that answers a question about one particular company or customer.**
