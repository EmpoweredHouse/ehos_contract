# ehos_contract

[![check](https://github.com/EmpoweredHouse/ehos_contract/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/EmpoweredHouse/ehos_contract/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/EmpoweredHouse/ehos_contract)](https://github.com/EmpoweredHouse/ehos_contract/releases/latest)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-blue)](LICENSE)

`ehos_contract` describes a business process as Elixir modules. The compiler checks the code
against these modules, the application runs on them, and the engine compares what occurred with
what they declare. This repository holds the engine and three packages around it. This page is
for a developer who meets the repository for the first time.
[The glossary](packages/ehos_contract/docs/glossary.md) defines each word of the engine.

> **Status:** before version 1.0. A minor version can break an application, and the changelog of
> each package tells how to upgrade. The packages install from git, not yet from Hex.

It is a library for Elixir 1.18 or later. It keeps its events in PostgreSQL through Ecto, runs
deferred work in Oban, and draws its dashboard in Phoenix LiveView. The languages of the domain
and the contract are [Spark](https://hexdocs.pm/spark) DSLs.

## Where does it fit?

`ehos_contract` is one part of EHOS, a platform for the software that a company builds and owns.
EHOS has three repositories:

| Repository | What it holds | Licence |
| --- | --- | --- |
| `eh-os` | The platform: the console, the API and the Kubernetes operator. They deploy, secure, record and connect the applications of a company. The repository is private today. | Elastic License 2.0 |
| [`ehos-tools`](https://github.com/EmpoweredHouse/ehos-tools) | The tools to build on EHOS: `ehosctl`, the command line; `ehos_app`, the application template; `ehos_design`, the design system. | Apache 2.0 |
| `ehos_contract`, this repository | The contract language and its engine. A team describes one part of its business as commands, events and queries, and an application runs that contract. | Apache 2.0 |

The three work together:

1. A developer generates an application with `ehosctl`, from the template `ehos_app`.
2. The application describes its business in contracts of `ehos_contract`.
3. EHOS deploys the application and applies what its contracts declare.

The engine does not need EHOS. An Elixir application can use it alone. The package
`ehos_contract_auth` connects an application to EHOS.

## Why use it?

- **The compiler refuses code that contradicts the model.** An implementation that emits an event
  that its command does not declare does not compile.
- **The examples of the business are tests.** Each scenario of a contract runs as a test of its
  implementation.
- **The engine finds where the running system does not do what the business agreed**, also when
  no error occurs.
- **An AI assistant reads the model instead of a guess.** The compiler gives it the same feedback
  that it gives a developer. [The Claude Code plugin](plugins/ehos-contract/README.md) gives it
  skills that write contracts by the rules of the engine.

[The vision](VISION.md) tells why the model lives beside the code.

## What does a contract look like?

A contract declares what a unit of the business decides: its commands, its events, and who issues
each command. This is a part of one:

<!-- not compiled: an excerpt; the full example is in the engine's README -->
```elixir
aggregate :application, "Application" do
  identity :application_id

  command :approve_application, "Approve an application",
    by: :reviewer,
    emits: :application_approved

  event :application_approved, "Application approved"
end
```

The [README of the engine](packages/ehos_contract/README.md) shows the domain, the contract and the
implementation together.

## What does the report show?

A process module declares a promise: after a case is opened, within 3 days its invoice is filed, or
the case is flagged for review. In one month, 40 cases were opened. The code filed 39 of them, and
did not file or flag one. This is a part of what `mix ehos_contract.report` prints for the month:

```text
PROCESS: Invoice filing
  Runs in this period: 40, one per case_id.
  Rule: after "Case opened" within 3 days, "Invoice filed" follows, or else "Invoice flagged for manual review".
    BREACHED in 1 of 40 runs.
```

The report does not show a stack trace or the contents of the invoice. It shows that the system did
not do what the business agreed, one time in 40.

![The application runs on the contracts and appends events, and conformance compares the log with what the contracts and process modules declare.](packages/ehos_contract/docs/img/conformance-flow.svg)

[What is ehos_contract?](packages/ehos_contract/docs/introduction.md) tells each step of this
picture, and what the engine does not do.

## Install the engine

You need Elixir 1.18 or later, an Ecto repo on PostgreSQL, and Oban 2.20 or later on the same repo.

1. Add the package to `deps/0` in `mix.exs`. Add `tag:` with the
   [latest release](https://github.com/EmpoweredHouse/ehos_contract/releases/latest), for example
   `tag: "v0.23.0"`, so that an update is a decision of yours:

   ```elixir
   {:ehos_contract,
    git: "https://github.com/EmpoweredHouse/ehos_contract.git",
    sparse: "packages/ehos_contract"}
   ```

2. Add the compiler of the engine in `project/0`:

   ```elixir
   compilers: Mix.compilers() ++ [:ehos_contract]
   ```

3. Run `mix deps.get`.

**Result:** Mix fetches the package, and `mix.lock` pins its commit.
[Getting started](packages/ehos_contract/docs/getting-started.md) continues from here: you write
a contract, run its scenarios as tests and dispatch a first command.

## Which packages does it hold?

| Package | What it does |
| --- | --- |
| [`ehos_contract`](packages/ehos_contract) | The engine: the domain and contract languages, dispatch, the log, conformance. |
| [`ehos_contract_web`](packages/ehos_contract_web) | A dashboard that an application mounts. It shows the conformance and the graph of each contract. |
| [`ehos_contract_graph`](packages/ehos_contract_graph) | Draws the graph of a contract or a domain in a LiveView. |
| [`ehos_contract_auth`](packages/ehos_contract_auth) | Connects an application to the platform that hosts it: it verifies the credentials that the platform issues. |

The README of each package links to how to install it. A release is a tag of this repository,
`vX.Y.Z`. The `CHANGELOG.md` of each package tells what changed, and [`ROADMAP.md`](ROADMAP.md)
tells what is planned.

## Get help

- Ask a question or propose an idea in
  [Discussions](https://github.com/EmpoweredHouse/ehos_contract/discussions).
- Report a bug as an [issue](https://github.com/EmpoweredHouse/ehos_contract/issues/new/choose).
- Report a vulnerability privately, as [SECURITY.md](SECURITY.md) tells. Do not open a public issue.

[SUPPORT.md](SUPPORT.md) tells which channel to use for what.

## Develop the library

[CONTRIBUTING.md](CONTRIBUTING.md) tells how to make a first contribution, how to run the gate of
the repository, and how work goes to `main`. The [code of conduct](CODE_OF_CONDUCT.md) applies in
the issues and the pull requests, and wherever someone represents the project.

## Next steps

- [What is ehos_contract?](packages/ehos_contract/docs/introduction.md): what the engine does,
  and what it does not do.
- [Getting started](packages/ehos_contract/docs/getting-started.md): install the engine and
  dispatch a first command.
- [Write a domain, a contract and a process module](packages/ehos_contract/docs/contract.md): the
  full task.
- [Enable the ehos-contract plugin](plugins/ehos-contract/README.md): the skills for an assistant.

## Background

The design record holds the first decisions and the alternatives that they rejected:

- [The starting assumptions](docs/adr/architecture.md), written under the earlier name `pns`.
- [The contract language, version 2](docs/adr/contract-v2.md).
- [Design rationale](docs/adr/design-rationale.md) and [technology notes](docs/adr/technology-notes.md).

## Licence

[Apache 2.0](LICENSE). [`NOTICE`](NOTICE) lists the third-party software that the packages bundle.
