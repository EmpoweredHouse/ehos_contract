# Get help

This page tells where to ask a question about `ehos_contract`, and where to report a problem. It is
for a developer who uses the packages of this repository.

| If you want to | Use |
| --- | --- |
| Ask how to write a contract or use a package | [Discussions](https://github.com/EmpoweredHouse/ehos_contract/discussions) |
| Propose an idea that is not ready for an issue | [Discussions](https://github.com/EmpoweredHouse/ehos_contract/discussions) |
| Report a bug | an issue from the [Bug template](https://github.com/EmpoweredHouse/ehos_contract/issues/new/choose) |
| Ask for something that a contract cannot say, check or report | an issue from the [Feature template](https://github.com/EmpoweredHouse/ehos_contract/issues/new/choose) |
| Report a vulnerability | private vulnerability reporting, as [SECURITY.md](SECURITY.md) tells |

Before you ask, read the [documentation of the engine](packages/ehos_contract/docs/introduction.md)
and [the compile refusals](packages/ehos_contract/docs/refusals.md). Each refusal has a code and
tells what to change.

## What is supported

- The latest release of each package. A fix comes in a new version, not as a backport.
- Installation from git, at a tag of this repository. The packages are not on Hex yet.
- Elixir 1.18 or later, with Erlang/OTP 27 or later. The continuous integration of the repository tests
  the oldest and the newest of these versions.

## Next steps

- [Getting started](packages/ehos_contract/docs/getting-started.md): install the engine and
  dispatch a first command.
- [CONTRIBUTING.md](CONTRIBUTING.md): fix the problem yourself, in a pull request.
