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
