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

## [0.26.0] - 2027-01-02

### Changed

- **Breaking:** Requires `ehos_contract` 0.26.0 instead of 0.25.0. (EmpoweredHouse/ehos_contract#852)

### Fixed

- An application whose boundary has `EhosContract.Auth` in its `deps` can call every documented module of the package, such as `EhosContract.Auth.People`, `EhosContract.Auth.Grants` and `EhosContract.Auth.Mail`. The package did not export them, so Boundary warned of each call, and a build that treats warnings as errors failed. After the upgrade, run `mix compile --force` one time in each environment that you build (`MIX_ENV`), because Boundary keeps the old list of exports in `_build`. A `dirty_xrefs` that names one of these modules still compiles, and you can then remove it. (EmpoweredHouse/ehos_contract#860)

## [0.25.0] - 2026-12-30

### Added

- `EhosContract.Auth.People.list/1` and `all/1` take `in:`, to list everyone in the company or only the people with a role in this application, and `capabilities:`, to list only the people who hold each capability named. The new `check/1` says for up to 100 people whether each holds the capabilities, and an error is never a `false`. If EHOS does not say whose people it lists, as before 0.51.0, a call that names one answers `{:error, :unsupported}`, and never the list of the whole company. (EmpoweredHouse/ehos_contract#844)
- `mix ehos_contract.manifest` reads `ehos.yaml/v9`, where `needs.people` says whose people the application lists (`list: application` or `list: company`) and whether it checks their capabilities (`capabilities: check`). It writes `ehos.manifest/v11` for it. Deploy it only to EHOS 0.51.0 or later: with EHOS 0.50.0, a call that names a list answers `{:error, :unsupported}`, EHOS 0.49.0 refuses each reading of the people by such an application, and an earlier one refuses the manifest. (EmpoweredHouse/ehos_contract#844)
- `EhosContract.Auth.People.Directory` has two optional callbacks, `get/2` and `check/1`. `Directory.Static` and `Testing.People` answer them, and take `application:` and `capabilities:` for each person. (EmpoweredHouse/ehos_contract#844)
- `EhosContract.Auth.People` takes `deadline:`, in milliseconds, on each call. It covers the whole call, with the wait for the credential, so a call from a database transaction does not hold a connection for 40 seconds when EHOS is slow. (EmpoweredHouse/ehos_contract#617)

### Changed

- **Breaking:** Requires `ehos_contract` 0.25.0 instead of 0.24.0. (EmpoweredHouse/ehos_contract#847, EmpoweredHouse/ehos_contract#842)
- **Breaking:** `EhosContract.Auth.People` reads the people at `/api/v1/people`, not at the old address `/api/people`. A test with an EHOS of its own must answer at the new address. (EmpoweredHouse/ehos_contract#345)
- **Breaking:** `EhosContract.Auth.People.get/2` raises `ArgumentError` for an option it does not take. Before, it ignored the option: remove such an option from your calls. (EmpoweredHouse/ehos_contract#844)
- **Breaking:** `EhosContract.Auth.People.Directory.Static.get(id, [])` reads the empty list as no options, and answers over the configured people. Before, it answered over no people: give people of your own with `get/3`. (EmpoweredHouse/ehos_contract#844)

### Fixed

- `EhosContract.Auth.People.list/1` with `q: ""`, as an empty search box gives, lists the people as without `q:`. Before, EHOS refused it, and the call answered `:unavailable`. (EmpoweredHouse/ehos_contract#844)

### Security

- **Breaking:** The credential verifier requires `mint` `~> 1.12 and >= 1.12.2`, no longer 1.12.1. Mint 1.12.2 fixes EEF-CVE-2026-155482: a server that sends a very large content length can make each call to it use much processor time. Run `mix deps.update mint` with this version. (EmpoweredHouse/ehos_contract#850)

## [0.24.0] - 2026-12-25

### Added

- `assert_every_entry_refuses/3` checks a page signed in through EHOS: an entry `{:browser, fn browser_token -> … end}` gets a browser signed in without the capability, a capability takes a list of entries, each with a subject of its own, and `scopes:` reaches every credential and browser. A door passes on at least one `refused` row with `missing_capability`, so a page whose mount asks as well passes. The check raises on an option it does not take, and on an entry of another shape (EmpoweredHouse/ehos_contract#815)

### Changed

- **Breaking:** Requires `ehos_contract` 0.24.0 instead of 0.23.0. (EmpoweredHouse/ehos_contract#814, EmpoweredHouse/ehos_contract#829, EmpoweredHouse/ehos_contract#830, EmpoweredHouse/ehos_contract#834, EmpoweredHouse/ehos_contract#835)

### Security

- **Breaking:** The credential verifier requires `plug` `~> 1.20 and >= 1.20.5`, no longer `~> 1.16`, as the engine does. Its sign-in router reads query strings, and its development router query strings and forms, through Plug. Plug limits how deep their keys nest from 1.16.4, 1.17.2, 1.18.3 and 1.19.3 on (CVE-2026-54892), and how many parameters they hold from 1.20.5 on (CVE-2026-130409). A host on an older Plug runs `mix deps.update plug`. (EmpoweredHouse/ehos_contract#829)
- **Breaking:** The credential verifier requires `mint` `~> 1.12 and >= 1.12.1`, no longer `~> 1.11`, `plug_crypto` `~> 2.0 and >= 2.2.1`, and, as the engine does, `postgrex` `~> 0.23 and >= 0.23.1`. It fetches key sets and talks to EHOS over TLS through Req and Mint, and Mint 1.12 fixes six advisories. The critical one: a trust store that held a server's own certificate accepted any host name for a server with that certificate's key (CVE-2026-144982). Mint 1.12 also sets a send timeout of 30 seconds by default, and no longer trusts a certificate that is neither a CA nor self-signed when the trust store holds it. Mint 1.12.1 no longer crashes every connection on the default trust store when the system's store holds a certificate it cannot decode, as the macOS keychain can. Plug.Crypto 2.2.1 keeps a key and a compared secret out of the stack trace of a failed guard (CVE-2026-105963); the verifier's own checks already kept them out. A host runs `mix deps.update mint plug_crypto postgrex hpax db_connection`. (EmpoweredHouse/ehos_contract#834)

## [0.23.0] - 2026-12-14

### Changed

- **Breaking:** Requires `ehos_contract` 0.23.0 instead of 0.22.0. (EmpoweredHouse/ehos_contract#793, EmpoweredHouse/ehos_contract#796)

## [0.22.0] - 2026-12-04

### Added

- **Breaking:** `verify/2` reads the `client_id` and `act` claims of a credential into the actor: the client
  that EHOS issued the credential to, and the party that acts for the subject. Of `act`, it
  keeps `sub`, `client_id` and the nested `act` at each level, at most 4 levels. A credential
  without `client_id` is accepted, and its actor names no client. A `client_id` that is not a
  string, is blank, has a NUL or is longer than 255 bytes, and an `act` of another form or
  with such a `sub` or `client_id`, get `:bad_signature`. Each row
  of `ehos_contract_auth_decisions` records both, in two new columns, or `NULL`.
  `EhosContract.Auth.Testing.credential/4` takes `client_id:` and `act:`. The storage moves to
  version 5: add a migration that calls `EhosContract.Auth.Migrations.up(version: 5)`, and run
  it before you deploy. Without it, each call with a credential fails when the package writes
  its decision row. This version needs the engine that records the client. (EmpoweredHouse/ehos_contract#768)
- `EhosContract.Auth` does not start on storage at another version than the release needs.
  The key process reads the version on the engine's repo, where the decisions are written,
  when it starts. If the storage is missing or older, it raises `ArgumentError` with the
  migration to add. Before, the application started, and each call with a credential failed
  when it wrote its decision row. Each version now also records
  the oldest release that runs on it, as the comment of `ehos_contract_auth_decisions`, and
  version 5 records version 4. On newer storage, the release starts when that record names it
  or an older version, and logs a warning. If the database does not answer, the release starts
  and logs an error, as it does when it cannot read its keys. (EmpoweredHouse/ehos_contract#769)

### Changed

- **Breaking:** Requires `ehos_contract` 0.22.0 instead of 0.21.1. (EmpoweredHouse/ehos_contract#768, EmpoweredHouse/ehos_contract#770, EmpoweredHouse/ehos_contract#755, EmpoweredHouse/ehos_contract#763, EmpoweredHouse/ehos_contract#771, EmpoweredHouse/ehos_contract#774, EmpoweredHouse/ehos_contract#776)

### Fixed

- **Breaking:** `EhosContract.Auth.verify/2` refuses a credential whose `sub` is longer than 255 bytes.
  It returns `{:error, :bad_signature}`. Before, a `sub` longer than about 2.7 KB was
  accepted, and the insert of its decision row failed, so each call with it failed. A `sub`
  of 256 bytes to about 2.7 KB worked, and is now refused. (EmpoweredHouse/ehos_contract#771)
- `EhosContract.Auth.Migrations.up/1` and `down/1` refuse storage that records a version
  newer than `current_version/0`. They raise `ArgumentError` and name both versions. Before,
  `up/1` did nothing and returned `:ok`, so a host that ran an older release's migration did
  not learn that a newer release had migrated its storage, and `down/1` failed with an
  `UndefinedFunctionError` that named no version. (EmpoweredHouse/ehos_contract#773)
- A comment on `ehos_contract_auth_keys` that is not a version stops the start of
  `EhosContract.Auth.Keys` and refuses `EhosContract.Auth.Migrations.up/1` and `down/1` with
  an `ArgumentError` that names the table. The package records the version of its storage
  in that comment. Before, the error said only that the text is not an integer. (EmpoweredHouse/ehos_contract#774)
- **Breaking:** `EhosContract.Auth.Migrations.up/1` and `down/1` refuse a `:version` outside
  `initial_version/0` to `current_version/0`. They raise `ArgumentError` and name the versions
  that the release has. Before, `up(version: 6)` and `down(version: 0)` failed with an
  `UndefinedFunctionError` that named no version, and `up(version: 0)` and `down(version: 6)`
  did nothing. A migration that makes such a call now fails: change it to call a version from 1
  to 5, or remove the call. (EmpoweredHouse/ehos_contract#776)

## [0.21.1] - 2026-12-03

### Changed

- Requires `ehos_contract` 0.21.1 instead of 0.21.0. (EmpoweredHouse/ehos_contract#740)

### Fixed

- When `mix ehos_contract.bundle` refuses a bundle, it removes only the files and directories
  that the run made. Before, it removed `bundle.json`, the manifest, `ehos.assistant.json` and
  all of `graph/` by name, also a file or a `graph/` that another process wrote into the output
  directory during the run. Before it removes a file in `graph/`, it checks that `graph/` is
  still a directory and not a link. It also removes a file whose write failed half way. (EmpoweredHouse/ehos_contract#743)
- `mix ehos_contract.bundle` writes the manifest only as a new file, as it writes the other
  files of the bundle. If another process wrote a manifest into the output directory during
  the run, the task refuses the bundle and keeps that file. The task makes the output
  directory itself, and a refusal removes the directories that the run made above it. If
  another process made the output directory during the run, the task refuses the bundle and
  does not remove that directory. (EmpoweredHouse/ehos_contract#753)

## [0.21.0] - 2026-12-02

### Changed

- **Breaking:** `mix ehos_contract.bundle` writes the bundle format `ehos.bundle/v3`. The bundle has a fourth
  file, `ehos.assistant.json`, which `mix ehos_contract.assistant --output` writes. The index,
  `bundle.json`, gives its path, its size and its SHA-256. Each bundle has this file, also when
  the application opens nothing to an AI assistant. EHOS takes the bundle only when it reads
  `ehos.bundle/v3`: before you deploy with this version, make sure that the EHOS of your
  installation reads it. `EhosContract.Auth.Bundle.index/4` takes the path of the assistant
  document, and replaces `index/3`. (EmpoweredHouse/ehos_contract#733)
- `mix ehos_contract.bundle` writes the graph documents and the assistant document only for the
  domain that the manifest names. Before, they had all the domains of
  `config :ehos_contract, applications:`. Thus a capability that another domain of the project
  opens to an AI assistant is not in the bundle of this application. A project with one
  domain gets the same bundle as before. (EmpoweredHouse/ehos_contract#734)

## [0.20.0] - 2026-11-28

### Added

- `mix ehos_contract.manifest` writes the events the contracts publish, with their fields, into
  `offers.publishes`, and the events of other applications that a policy handles, with the inboxes
  that take them, into `needs.subscribes`. A manifest with either is `ehos.manifest/v10`, which
  only an EHOS that reads it deploys; no EHOS release reads it yet. A manifest with neither keeps
  the version it had (#702).
- `mix ehos_contract.manifest` refuses, with what to change, what EHOS would refuse of those
  events: more than 100 publications or subscriptions, more than 100 fields in an event or 20
  inboxes for one, an event's or an inbox's name or a type past 255 characters, a field's name past
  63, a type that is not printable ASCII, and a subscription to an event of the application itself,
  under `ehos`, or of a publisher whose name is no application's. The manifest page lists each
  (#702).
- **Breaking:** `mix ehos_contract.manifest` refuses a project whose contracts of a domain other
  than the application's publish an event, or subscribe to one that a policy handles. The image
  runs their relays and inboxes, and the manifest names the events of one application. Build those
  contracts into the image of their own application, or take their `publish` and `subscribe` out
  (#702).

### Changed

- **Breaking:** the engine is required at `~> 0.19.0`, the release that builds the name of a
  published event, so a host moves the packages together.

## [0.19.0] - 2026-11-27

### Changed

- **Breaking:** the engine is required at `~> 0.18.0`, the release that lets a test's drain take its
  time from `at:` or the host's clock, so a host moves the two packages together. Nothing else in
  this package changed.

## [0.18.0] - 2026-11-27

### Changed

- **Breaking:** the engine is required at `~> 0.17.0`, the release that adds the domain's seed actor,
  so a host moves the two packages together. Nothing else in this package changed.

## [0.17.0] - 2026-11-24

### Changed

- **Breaking:** the engine is required at `~> 0.16.0`, the release that renames it, so a host moves the
  two packages together.
- **Breaking:** The package is called `ehos_contract_auth`, no longer `eh_os_contract_auth`: the
  application, the modules `EhosContract.Auth.*`, the tasks `mix ehos_contract.*` and
  `config :ehos_contract_auth`. Its storage follows in version 4, which renames its tables from
  `eh_os_contract_auth_*` to `ehos_contract_auth_*`; add a migration calling
  `EhosContract.Auth.Migrations.up(version: 4)`. The manifest names its engine `ehos_contract`.
  People signed in to the application's pages sign in once more: the session's key and the salt
  its tokens are encrypted with carry the package's name.
  The repository is `EmpoweredHouse/ehos_contract`, so a dependency from git names
  `github: "EmpoweredHouse/ehos_contract"`; GitHub forwards the old address.
- The development mode (`EhosContract.Auth.Development`) writes the address of `/dev/sign-in`, with
  its token, to `_build/dev/ehos_contract_auth/dev_sign_in` while it runs, in a directory that only
  the user can open (mode 0700). After a sign-out or in a new browser, `cat` shows the address
  again, so the application does not need a restart. A normal stop removes the file; a second start
  of the same project while the first runs leaves it alone, except on Windows. The start banner
  says so, and no longer prints `export EHOS_CONTRACT_DEV_TOKEN=…`.
- `mix ehos_contract.dev.credential` reads the token, and the application's address, from that
  file when `--token` and `EHOS_CONTRACT_DEV_TOKEN` are not given.

## [0.16.1] - 2026-11-20

### Fixed

- **A host can resolve idna 8.** This package requires `jsv ~> 0.28.0`, which accepts idna 6, 7
  or 8. It required `jsv ~> 0.26.2`, which accepts idna 6 or 7 only, so a Phoenix project made by
  `mix phx.new`, which locks idna 8.0.0, failed `mix deps.get` (#655). A host that requires jsv
  itself needs a version that `~> 0.28.0` accepts.

## [0.16.0] - 2026-11-20

### Changed

- **Breaking:** **the engine is required at `~> 0.15.0`**, however it is fetched: by version from Hex, and also
  when this package comes from git or a path. A host with an older engine is refused at `mix deps.get`.
  The engine 0.15.0 needs its storage at version 6: add a migration that calls
  `EhOsContract.Migrations.up(version: 6)`.

## [0.15.0] - 2026-11-17

### Added

- **`EhOsContract.Auth.Development.Router` takes a `stylesheet:` option** (#640): the path of the
  stylesheet that the development sign-in page links, `/assets/css/app.css` by default, or `nil`
  for none. It refuses anything but a path of the application that starts with `/`.

### Changed

- **The development sign-in page removes the token from its address** (#642). `GET /dev/sign-in`
  with the `token` parameter keeps the token's hash in the session, as before, and answers 303 to
  the same address without `token`, with every other parameter. The address bar no longer shows
  the token. The browser's history can still keep the first address, with the token. A request
  with the token only in the `x-dev-sign-in-token` header gets no redirect.

- **The development sign-in page looks like the application** (#640). `/dev/sign-in` links the
  application's stylesheet and draws its form with the EmpoweredHouse design system's tokens and
  daisyUI's classes, so an application that imports `ehos_design` shows the page in its own
  fonts, colours, buttons and fields. Without that stylesheet, the page keeps a plain look. A
  stylesheet with Tailwind but without daisyUI's `btn`, `input` and `checkbox` classes leaves the
  button and the text fields without a border and a background: give `stylesheet: nil` there.

## [0.14.0] - 2026-11-16

### Added

- **`ehos.yaml/v8` and `ehos.manifest/v9`** (#634), as EHOS 0.29.0 has them.
  `mix eh_os_contract.manifest` reads an `ehos.yaml/v8`, EHOS's file copied byte for byte. Its
  `kind` says if the workload is an application or a utility service, a workload with no contract
  that the applications of an environment call. Its `needs.services` names the utility services an
  application calls. The task writes an `ehos.manifest/v9` for it, with `kind` only when the file
  gives it and `needs.services` as written, in its order. It refuses a file with `kind: service`,
  since a project with contracts is an application, and a `needs.services` that names the
  application itself. The reader says each key that a utility service's file may not give at its own
  path. An older file makes the manifest it made before. `EhOsContract.Auth.Manifest.schemas/0`, and
  so what a release produces, now ends with `ehos.manifest/v9`, which only an EHOS that accepts it
  deploys.

## [0.13.1] - 2026-11-12

### Fixed

- **In the development mode, `GET /auth/ehos/sign-in` sends the browser to `/dev/sign-in`** (#628).
  Before, `EhOsContract.Auth.SignIn.Router` answered 503, because no EHOS answers in development,
  so a layout's "Sign in" link led to an error. `return_to` goes with the browser, as a path of the
  application.
- **A start in the development mode without a local EHOS logs a warning, not an error, about the
  key set** (#628). The error said that every credential is refused, which is not true for the
  credentials of the mode. Without the mode, the error stays.

### Security

- **A form of `/dev/sign-in` without a valid CSRF token gets 403 from the router, without an
  `Access-Control-Allow-*` header** (#623). Before, `Plug.CSRFProtection` raised, and the
  endpoint's error answer kept a header that a CORS plug in the endpoint had put on the request.
- **A request to the development router whose query string or body Plug cannot read gets the
  guard's 403, or Plug's status after the guard, without an `Access-Control-Allow-*` header**
  (#629): for example 400 for a malformed form or JSON body, or 413 for a body that is too large.
  Before, Plug's error was raised before the token was checked, and the endpoint's error answer
  kept a header that a CORS plug in the endpoint had put on the request.
- **`pin_keys: true` is refused in a release and in a container EHOS started, whatever Mix's
  environment is** (#620). Before, the package checked only the line and Mix's environment `:test`:
  a release that carries Mix, with `MIX_ENV=test` and the line in its configuration, trusted keys
  and answers that EHOS did not give. Now `EhOsContract.Auth`, `EhOsContract.Auth.SignIn` and
  `EhOsContract.Auth.Workload` refuse to start with the line, and `EhOsContract.Auth.Keys.pin/2` and
  the `EhOsContract.Auth.Testing` stand-ins raise, where `RELEASE_NAME`, `RELEASE_ROOT`,
  `EHOS_ISSUER` or `EHOS_AUDIENCE` is set. `mix test` sets none of them, so a test suite with the
  line in `config/test.exs` works as before. A `sign_in:`, `workload:` or `people:` configured in a
  test does not refuse the line.

## [0.13.0] - 2026-11-12

### Added

- **A development mode signs a person in on a developer's computer, where no EHOS runs** (#619).
  With `config :eh_os_contract_auth, development: true` in `config/dev.exs` and the new child
  `EhOsContract.Auth.Development` after `EhOsContract.Auth`, the application makes an Ed25519 key at
  start, keeps it in memory, and signs a credential for a person with the actors of the domain that
  the developer chooses: `sign_in/3` writes a browser session, and `credential/3` answers a bearer
  credential. The mode renews a session's credential when it expires, and a restart signs every
  session out and sends the browser to `/dev/sign-in`. The mode refuses to start unless Mix is
  started with a project loaded and the environment `:dev`, neither `RELEASE_NAME` nor
  `RELEASE_ROOT` is set, neither `EHOS_ISSUER` nor `EHOS_AUDIENCE` is set, and none of `sign_in:`,
  `workload:` and `people:` is configured. `forward "/dev", EhOsContract.Auth.Development.Router` in
  the router's `dev_routes` block mounts the page `/dev/sign-in`, where the developer chooses the
  actors and scope values, and the endpoint `/dev/credential`, from which `mix
  eh_os_contract.dev.credential` gets a credential, with the token in `EH_OS_CONTRACT_DEV_TOKEN`.
  The router answers only a request from a loopback address, with a `Host` of `localhost`,
  `127.0.0.1` or `[::1]`, and the token the mode prints at start; mount it after the block's other
  `/dev` routes. `EhOsContract.Auth.Keys.pin/2` admits the mode's own key outside a test, and no
  other, and trusts one such key at a time, so a restart of the mode leaves the old key untrusted;
  `pin_keys` does not start the mode. Without the switch, the child starts
  nothing. `docs/development.md` says how to set it up.

## [0.12.0] - 2026-11-05

### Changed

- **Breaking:** **the engine is required at `~> 0.14.0`**, however it is fetched: by version from Hex, and also
  when this package comes from git or a path. A host with an older engine is refused at `mix deps.get`.
- **The README starts as an overview, and three pages take its first sections** (#517). The README
  says what the package does and lists its parts. `docs/getting-started.md` takes "Installation" and
  "Wiring it", with the result of each step. `docs/credential.md`, a Reference page, takes "The
  credential" and "Over HTTP". `docs/decisions.md` takes "Deciding, and recording every decision".
  Hexdocs shows the three pages. The pages and the doc of `EhOsContract.Auth.Plug` now say that
  `www-authenticate` is `Bearer error="invalid_token"` for a refused credential. The pages also say
  that a recorded event gets a decision row too, and that `verify/2` does not read `iat` or `jti`.
  They say which scope values a row records as `NULL` and which as a digest, that a host's own
  Authorizer that refuses first leaves no row, and that a rollback of the caller's transaction
  removes the record of a refusal. The retention example now deletes in batches. Links change: `#installation`, `#wiring-it`,
  `#deciding-and-recording-every-decision`, `#over-http` and `#the-credential` of the README are
  now the three pages. The other sections of the README stay, and move in later pull requests.
- **Seven how-to pages take the README's sections on signing in, the people, mail, grants, calls
  outside the installation and the stand-ins** (#517). `docs/sign-in.md` has a diagram of the sign-in,
  configures `sign_in:` and starts its child only where EHOS gives `EHOS_SIGN_IN_APPLICATIONS` (#454),
  as the doc of `EhOsContract.Auth.SignIn` now does too, since EHOS also gives its client to an
  application that only reads the people or sends mail, and says how to protect a host's own routes
  behind the session from forgery: `same_site: "Lax"` on the cookie with `secure: true`,
  `protect_from_forgery` for the host's routes, and none in front of `EhOsContract.Plug` (#570).
  `docs/call-another-application.md`, `docs/people.md`, `docs/mail.md`, `docs/grants.md`,
  `docs/egress.md` and `docs/without-ehos.md` take the other sections. The pages now say that
  `may_grant:` is written in the domain, that the grant example covers every `delivery`, that
  `in_reply_to:` and `references:` take lists, that a people cursor also carries `state:`, which
  errors a mail call gives in which case, that the egress plugin raises for a request that uses only
  HTTP/2 also without `EHOS_EGRESS_PROXY`, and that the check against a stand-in in a release knows
  only the six stand-ins of the package. Links change: `#calling-a-host-outside-the-installation`,
  `#signing-people-in`, `#reading-the-companys-people`, `#sending-mail`, `#a-person-granting-a-role`
  and `#people-grants-and-mail-where-ehos-does-not-answer` of the README are now these pages.
- **The README is only the overview: four pages take its last sections** (#517).
  `docs/configuration.md` lists each key, each option of the child and each variable EHOS gives
  the workload; `docs/keys.md`, with a diagram, says where the keys come from and how the key
  process keeps them; `docs/testing.md` takes the host's tests; `docs/manifest.md` takes the
  manifest and the bundle. The pages and the docs of `EhOsContract.Auth.Keys` and
  `EhOsContract.Auth.Testing` now say that `pin_keys: true` belongs in `config/test.exs` alone, and
  list what the line unlocks (#560); the line under "Security" says what the package now checks.
  The doc of `EhOsContract.Auth.Manifest` says that no role binding in EHOS carries scope values
  yet, so a scoped capability called through EHOS gets `:unscoped_grant` (#561). The
  pages also say that a key EHOS removed stays trusted while the application cannot reach EHOS,
  which global Req options reach the fetch of the keys, and that `EHOS_CA_FILE` goes to the
  sign-in and the workload too. The manifest page says
  that EHOS gives its client for `needs.people` and `needs.mail` too, not only for `sign_in`. Links
  change: the README's `#generating-the-ehos-application-manifest` is now `docs/manifest.md`,
  `#configuration-from-ehoss-environment` is `docs/configuration.md`, `#in-a-hosts-tests` is
  `docs/testing.md`, and `#where-the-keys-come-from-and-what-to-configure-at-integration` is
  `docs/keys.md` and `docs/configuration.md`.
- **`docs/configuration.md` says what `SSLKEYLOGFILE` does to the application** (#591). Finch, the
  client under Req, writes the TLS secrets of a pool with `keep_secrets: true` to the file that the
  variable names, and the application does not start if Finch cannot open the file. The package does
  not check the variable, so keep it out of production.

### Fixed

- **With `SSLKEYLOGFILE` set, the package opens the file when a pool starts, not on each call to
  EHOS** (#595). The package starts one Finch pool for each set of connection options, and its calls
  go through it. Before, each call asked Req for a pool, and Finch opened the file again and did not
  close it, so a long-running application ran out of file descriptors. A pool that stops and starts
  again still leaves the files of the old pool open (#607). A `connect_options:` or `finch:` in
  `config :req, default_options` still does not get to the calls of the package. The package now
  starts an application of its own, which holds the pools. While that application is not started, as
  with `runtime: false` on the dependency, the key process cannot fetch the keys and refuses every
  credential with `:no_keys`, and the calls of the sign-in fail.
- **`Keys.pin/2` waits up to 10 seconds for the key process** (#591). The process can be in a fetch
  of the keys, such as the first one after it starts, which can take 5 seconds. Before, `pin/2`
  waited 5 seconds, so `Testing.credential/3` or `Testing.sign_in/3` could exit with a timeout. It
  now waits as long as `Keys.refresh/1` does.

### Security

- **Breaking:** **Test keys and plugs are trusted only where Mix's environment is `:test`** (#591).
  Before, the package checked only that `config :eh_os_contract_auth, pin_keys: true` was set. With
  the line in `config.exs` or `runtime.exs`, code in a release could trust keys and answers that
  EHOS did not give. Now `Keys.pin/2`, the `Testing` helpers and stand-ins, and the `plug:` option
  of each child also need Mix's environment to be `:test`, as in `mix test`, read when they are
  called. A release without the `:mix` application has no environment of Mix. A release that
  starts `:mix` takes the environment from `MIX_ENV`, so keep the line out of every release's
  configuration. A suite that runs `mix test` under another environment, such as `MIX_ENV=ci`,
  loses the test key and the stand-ins: run it under `:test`.
  `EhOsContract.Auth`, `EhOsContract.Auth.SignIn` and `EhOsContract.Auth.Workload` do not start
  when `pin_keys: true` is set and Mix's environment is not `:test`. Move the line to
  `config/test.exs`. `EhOsContract.Auth.Workload` now takes `plug:` only under the same rule, as
  the other two do. A `plug:` or `adapter:` in `config :req, default_options` still answers in
  place of EHOS in every environment, and a `plugins:`, `unix_socket:` or `finch_request:` there
  changes where its requests go (#601): keep it out of every configuration but the tests'.

## [0.11.0] - 2026-11-01

### Security

- **Breaking:** `eh_os_contract_auth` requires `jsv` `~> 0.26.2`, not `~> 0.25.0`. 0.26.2 fixes
  EEF-CVE-2026-117680 (CVE-2026-117680, GHSA-cvmg-hgv6-jqcp), which fails a host's `mix hex.audit` while
  its lock holds 0.25.0. `jsv` checks only the host's own `ehos.yaml` and bundle as it builds, and a release
  holds none of it. When a regex runs out of its backtracking budget, under `pattern`,
  `patternProperties` or `not`, validation now stops with one error, `indeterminate_pattern`, even
  where the value would match; 0.25.0 read it as no match. After 0.25.0, `jsv` also counts `minLength`
  and `maxLength` in code points (0.26.2) and reads `date-time` as RFC 3339 says (0.26.1). A host runs
  `mix deps.update jsv`, and removes any `ignore_advisories:` entry it added for this advisory (#543).

## [0.10.0] - 2026-10-29

### Added

- `EhOsContract.Auth.Mail.deliver/1` takes `idempotency_key:`, sent as EHOS's `Idempotency-Key`
  header, so a call answered `:outcome_unknown` can be made again with the same key and mails no
  one twice: for 24 hours EHOS answers a repeat with what the first call sent. Three new errors
  say why a repeat sent nothing: `:idempotency_key_reused`, `:idempotency_key_in_progress` and
  `:idempotency_key_abandoned`. EHOS 0.23.0 or later reads the key (#482).

### Changed

- **Breaking:** **the engine is required at `~> 0.13.0`**, however it is fetched: by version from Hex, and also
  when this package comes from git or a path. A host with an older engine is refused at `mix deps.get`.

## [0.9.0] - 2026-10-27

### Added

- **Mail where EHOS does not answer** (#477), as #475 did for people and grants: the behaviour
  `EhOsContract.Auth.Mail.Sender`, which `Mail` implements; `Mail.sender/0`, which reads
  `config :eh_os_contract_auth, mail_sender:` at each call and otherwise chooses EHOS's when
  `workload:` is configured and `Mail.Unconfigured`, answering `:unavailable`, when not;
  `Mail.Local`, which sends nothing and answers every message as taken, for development; and
  `Testing.Mail` with `stub_mail/1`, which tells a host's test each message as
  `{:ehos_mail, message}`. `sender/0` raises when it names `Mail.Local` or `Testing.Mail` while
  `workload:` is configured, and `Testing.Mail` needs `pin_keys: true`.

- **People and grants where EHOS does not answer** (#475): the behaviours
  `EhOsContract.Auth.People.Directory` and `EhOsContract.Auth.Grants.Granter`, which `People` and
  `Grants` implement; `People.directory/0` and `Grants.granter/0`, which read
  `config :eh_os_contract_auth, people_directory:` / `granter:` at each call and otherwise choose
  EHOS's when `workload:` or `sign_in:` is configured and an `Unconfigured` one answering
  `:unavailable` when not; `People.Directory.Static` (the configured people) and `Grants.Local`
  (every grant made) for development; `Testing.People`, `Testing.Grants`, `stub_people/1` and
  `stub_grants/1` for a host's tests, held per test and its processes; and `People.all/1`, every
  page up to `max:`, `{:error, :too_many}` past it. A stand-in never answers for EHOS in a release:
  the choice raises when it names `Static`, `Local` or a `Testing` one while `workload:` or
  `sign_in:` is configured, and the `Testing` ones need `pin_keys: true`.

- **`ehos.yaml/v7` and `ehos.manifest/v8`** (#453), as EHOS 0.21.0 released them.
  `mix eh_os_contract.manifest` reads an `ehos.yaml/v7`, EHOS's file copied byte for byte, whose
  `needs.compute` asks for the CPU (`cpu`, a request) and memory (`memory`, the request and the
  limit) the workload's containers need. It writes an `ehos.manifest/v8` for it, with
  `needs.compute` as written, whether or not a role may grant another; an older file makes the
  manifest it made before. `EhOsContract.Auth.Manifest.schemas/0`, and so what a release produces,
  now ends with `ehos.manifest/v8`, which only an EHOS from 0.21.0 deploys.

- `EhOsContract.Auth.Mail.deliver/1` takes `verify_html: true`, which asks EHOS to refuse the
  message's HTML, as `{:invalid, reasons}`, when it holds a script, a form, a frame, an event
  attribute or an address whose scheme a message does not need, rather than send it; EHOS never
  changes the HTML. It needs EHOS 0.21.0 or later (#469).

- **`mix eh_os_contract.bundle --output-dir <dir>`** writes the bundle EHOS takes with an image:
  `ehos.manifest.json` as `eh_os_contract.manifest` writes it, every graph document in `graph/` as
  `eh_os_contract.graph --output-dir` writes them, and `bundle.json`, which names each file with
  its size and SHA-256. It refuses a directory that holds anything, checks the index
  against EHOS's schema of `ehos.bundle/v1`, carried unchanged in `priv/schemas/ehos.bundle/`, and
  writes nothing EHOS would refuse (#456).

### Changed

- **Breaking:** **the engine is required at `~> 0.12.0`**, however it is fetched: by version from Hex, and also
  when this package comes from git or a path. A host with an older engine is refused at `mix deps.get`.

- **Breaking:** EHOS 0.21.0 and later send `html:` as given, where earlier ones cleaned it of
  scripts and forms. A host that puts a value it did not write into its HTML escapes it, and may
  pass `verify_html: true` as a backstop (#469).

### Security

- **Breaking:** `eh_os_contract_auth` names `jose` itself, `>= 1.11.13 and < 2.0.0`, which it reached
  only through `joken` before: 1.11.13 fixes eight advisories against 1.11.12 (EEF-CVE-2026-65625 to
  EEF-CVE-2026-65632), and this package verifies credentials with it. A host whose lock holds an older
  `jose` runs `mix deps.update jose` (#471).

## [0.8.0] - 2026-10-26

### Added

- **`EhOsContract.Auth.Testing.sign_in/3` and `sign_out/1`**: a host's test signs a browser in without EHOS
  and puts the returned token in its session under `EhOsContract.Auth.Session.session_key/0`, so a page
  behind `EhOsContract.Auth.Session` is tested through the real plug, `Session.actor/2` included, and
  signed out again. Without an `EhOsContract.Auth.SignIn` child, a stand-in that never calls EHOS takes its
  name for the rest of the run, so a test that starts a sign-in child of its own gives it another `name:`.
  The stand-in cannot renew: past the credential's ten minutes, or for another application's credential,
  the session answers `:ehos_unavailable`. `use EhOsContract.Auth.Testing` imports both, so a test module
  defining its own `sign_in/2`, `sign_in/3` or `sign_out/1` beside it renames it or imports with `only:`.

### Changed

- **Breaking:** **the engine is required at `~> 0.11.0`**, however it is fetched: by version from Hex, and also
  when this package comes from git or a path. A host with an older engine is refused at `mix deps.get`.
- **Breaking:** `EhOsContract.Auth.Mail.deliver/1` answers `{:error, :outcome_unknown}` when some
  messages may have been sent: any failure of the transport but those below, a timeout even while
  connecting, a failed TLS handshake and an unreachable host included, a 5xx, a 408, or a 200 it
  cannot read. `:unavailable` now means nothing was sent, so the call may be made again: no
  credential, a name that does not resolve, a connection refused, an address that is not https, or
  a refusal EHOS never gives.
  Before, `:unavailable` meant either, and an application could not tell a retry that is safe from
  one that mails someone twice. A host that matches every reason adds `:outcome_unknown`; one that
  retried on `:unavailable` now retries only what was not sent (#451).

### Security

- The warnings `EhOsContract.Auth.Workload`, `EhOsContract.Auth.People` and
  `EhOsContract.Auth.Mail` log when EHOS cannot be reached name only what failed: a transport's
  reason, a TLS alert's name or an exception's module. They printed the whole exception, which,
  raised inside the request, may hold its headers and the credential in them, as
  `EhOsContract.Auth.Grants` already did not (#451).

## [0.7.0] - 2026-10-24

### Added

- **`ehos.yaml/v6` and `ehos.manifest/v7`** (#429), as EHOS 0.20.0 releases them.
  `mix eh_os_contract.manifest` reads an `ehos.yaml/v6`, EHOS's file copied byte for byte, whose
  `needs.mail` asks to send mail through EHOS, to the company's people (`internal`) or to any address
  (`external`), with the domains where the answers arrive. It writes an `ehos.manifest/v7` for it,
  with `needs.mail` as written, whether or not a role may grant another; an older file makes the
  manifest it made before. `EhOsContract.Auth.Manifest.schemas/0`, and so what a release produces,
  now ends with `ehos.manifest/v7`, which only an EHOS from 0.20.0 deploys.

- **Sending mail through EHOS** (#436). `EhOsContract.Auth.Mail.deliver/1` sends a
  message to people in EHOS's directory by their id, or, under an `external` agreement, to any
  address, with HTML and attachments, as the application itself. It answers each recipient's
  `EhOsContract.Auth.Mail.Result`, or why nothing was sent.
- **`EhOsContract.Auth.Workload`**, the process that holds the application's own credential at
  EHOS, which reading the people and sending mail share, configured by
  `config :eh_os_contract_auth, :workload`.

### Changed

- **Breaking:** **the people client's process is registered as `EhOsContract.Auth.Workload`** (#436),
  whichever child starts it. A host that passes `server: EhOsContract.Auth.People`, or looks the
  process up by that name, drops it or names `EhOsContract.Auth.Workload`. Both children have
  that id, so a supervisor given both refuses to start: list one.
- **`:not_asked` from `EhOsContract.Auth.People`** now means the deployment asks for neither the
  people nor mail: one that asks for mail alone is given a credential, and the people API answers
  `:not_agreed` (#436).
- **Breaking:** **the engine is required at `~> 0.10.0`** (#421), however it is fetched: by version from Hex, and also when this
  package comes from git or a path, where Mix now holds the engine's version to it. A host whose engine is older
  than 0.10.0 is refused at `mix deps.get`.

### Deprecated

- **`config :eh_os_contract_auth, :people` and `EhOsContract.Auth.People` as a child** (#436): they
  still start `EhOsContract.Auth.Workload`, and `:people` logs a warning at boot; name the child
  and `:workload` instead. Setting both `:workload` and `:people` is refused at boot.

## [0.6.0] - 2026-10-23

### Added

- **`ehos.yaml/v5` and `ehos.manifest/v6`**, as agreed with EHOS. `mix eh_os_contract.manifest` reads an
  `ehos.yaml/v5`, EHOS's file copied byte for byte, whose `needs.egress` names the hosts outside the installation
  the workload reaches, and writes an `ehos.manifest/v6` for it, whether or not a role may grant another, with
  the hosts as written. An older file makes the manifest it made before. `EhOsContract.Auth.Manifest.schemas/0`,
  and so what a release produces, now ends with `ehos.manifest/v6`, which only an EHOS that accepts it deploys.
- **`EhOsContract.Auth.Egress.attach/1`**, a Req plugin for the client that calls a host outside the
  installation (#415): where EHOS gives `EHOS_EGRESS_PROXY`, an `https` call goes through the application's
  proxy, TLS still verified against the host's own name; a host `NO_PROXY` names, such as EHOS or another
  application, and a plain `http` URL go directly; each redirect is decided again; without the variable it does
  nothing. A request with its own `:finch` pool is refused, since Req cannot give it a proxy, and so is an `https`
  request that speaks HTTP/2 alone, which Mint would open without the proxy.
- **Requires Mint 1.11**, past GHSA-gvrc-75rc-7gj9, GHSA-q95c-ccq6-j5j6 and GHSA-9x8p-qrf4-jq7g, since the plugin
  points it at servers outside the installation.

### Fixed

- **A value of `ehos.yaml` that ends in a line break is refused**, in every version, as EHOS refuses it: an
  application named `ledger` and a newline, a probe path, a secret's, an endpoint's or a host's name. A pattern's
  `$` in EHOS's schema ends the text, and the validator read it as PCRE does, where it matches before a final
  line break; the generator then wrote a manifest EHOS refused at deploy.

## [0.5.0] - 2026-10-21

### Added

- **The manifest carries a role's grant rule**, as agreed with EHOS. A role whose actor has
  `may_grant:` carries `may_grant`, the roles it may grant, and the manifest is then `ehos.manifest/v5`,
  which EHOS accepts from 0.13.0 on. A domain without a rule keeps the version and the
  digests it had. A rule naming an actor that holds no capability, and so is no role, or a rule on such an
  actor, is refused with what to change, and so is, for a domain given as a map, what the domain's `D4` would
  refuse. `EhOsContract.Auth.Manifest.schemas/0` lists `ehos.manifest/v5`.
- **A signed-in person grants and revokes a role their rule lets them give**, as EHOS's grants
  are designed. `EhOsContract.Auth.Grants.grant/3` and `revoke/4`, from the person's request,
  exchange their credential for one to EHOS as the sign-in's client and call EHOS's grant routes, which EHOS
  serves from 0.14.0 on. A grant answers an `EhOsContract.Auth.Grants.Grant`: the person's
  id, whether they were invited or have joined, whether the role was bound now or before, and whether a link was
  mailed; a refusal answers EHOS's code. Nothing is configured beyond sign-in, no credential is kept, and nothing
  is retried.

### Changed

- **The documentation's examples name no client** (the publication programme, PB3, #375). The module docs,
  the README and the older entries of this changelog took their audience, contract and capabilities from a real
  clinic; they now use an invented one (`clinic/production`, `Clinic.Contracts.VisitSettlement`). Nothing a host
  calls changed.

## [0.4.0] - 2026-10-17

### Added

- **`sign_in: absolute_limit`**: how long a session lasts from the person's sign-in at EHOS, in
  seconds, from a minute to 366 days; twelve hours when not given, as before. A host maps it from
  `EHOS_SIGN_IN_ABSOLUTE`, which EHOS gives every workload with its installation's limit, so the session ends
  when EHOS's does; nil is not given, and a value out of range stops the host at boot.

### Fixed

- **Signing in asks EHOS for `max_age` of the session's absolute limit**, so EHOS never returns a sign-in older than the session would accept, and refuses a sign-in older
  than it. With an installation's limit longer than the application's, EHOS gave a code for a sign-in the new
  session refused at once, and the browser went between the page and EHOS without end. An application must run
  this version before its installation raises its limits.

## [0.3.0] - 2026-10-17

### Added

- **`ehos.yaml/v4` and `ehos.manifest/v4`** (#306). `mix eh_os_contract.manifest` reads an
  `ehos.yaml/v4`, EHOS's file copied byte for byte, and writes an `ehos.manifest/v4` for it, so an application
  can name `needs.database.seed`, the command EHOS runs to seed an ephemeral environment, and `needs.secrets`,
  the secrets its workload is given as environment variables. Both are carried as written. A v1 to v3 file
  still makes the manifest it made before. `EhOsContract.Auth.Manifest.schemas/0`, and so what a release
  produces, now ends with `ehos.manifest/v4`, which only an EHOS that accepts it (0.9 and later) deploys.

## [0.2.0] - 2026-10-16

### Removed

- **Breaking:** `mix eh_os_contract.manifest` no longer writes `process` on a capability of `offers.capabilities`,
  because a contract can no longer declare a process (engine, plan DD, stage P2h, eh-os-contract#221). EHOS keeps
  the field optional and reads it nowhere; a consumer that compared a manifest field by
  field finds it gone.

## [0.1.0] - 2026-10-11

### Added

- **`EhOsContract.Auth.Manifest.schemas/0` lists the versions of EHOS's manifest the package writes**
  (EHOS's release procedure, eh-os-contract#275): `["ehos.manifest/v2", "ehos.manifest/v3"]`, what a release of this
  repository says it produces, and what an EHOS has to accept for every manifest `build/3` writes.

- **eh-os-contract#252: the application reads EHOS's people as itself.** `EhOsContract.Auth.People`,
  a child configured with `config :eh_os_contract_auth, people: [client_id:, client_key_file:]`, takes a
  credential with OAuth's client credentials grant and the client key EHOS gives, renews it, and answers `list/1`
  and `get/2` with `EhOsContract.Auth.People.Person`s, or `:not_agreed`, `:not_found`, `:not_asked`,
  `:rate_limited` or `:unavailable`. The README says a person's key is the `sub` sign-in gives, which is their
  `id` here.

- **eh-os-contract#252: `ehos.yaml/v3` and `ehos.manifest/v3`.** The generator reads `ehos.yaml/v3`,
  EHOS's schema copied unchanged, whose `needs.people: read` asks to read the company's people, and writes an
  `ehos.manifest/v3` for it. A v1 or v2 file still gives an `ehos.manifest/v2`.
  - **Action:** none for an application that does not read the people. One that does writes `schema: ehos.yaml/v3`
    and `needs.people: read`, and needs an EHOS that accepts `ehos.manifest/v3`.

- **eh-os-contract#133: the manifest offers queries and recordings.** `mix eh_os_contract.manifest` writes a
  capability for every command, query and recording a human actor may make, each naming its declaration as
  `command`, `query` or `record`, as EHOS names them, and the roles hold them all. Until now a deployed application's
  people were refused every query their pages asked (`missing_capability`) and could record nothing.
  - **Breaking:** an EHOS that does not name capabilities by kind refuses such a manifest (`"query" is not a field of ehos.manifest/v2`);
    deploy EHOS first.

- **EB3b (#78): other applications' credentials.** `Session.credential/3` takes the session (a connection or a
  LiveView's session map) and an application's name in `sign_in: [applications: ...]`, and returns the person's
  credential for that application. It is renewed like the application's own, under the same lease, with the
  application's address as `resource`, and handed out as EHOS issued it, unverified (S8).
  - **New refusal:** `{:error, :refused}` when EHOS answers `invalid_target`. It is remembered for ten minutes,
    and EHOS is not asked again until then. The refresh token is kept, the session goes on, and a credential
    held for that application is dropped.
  - **A name `applications` does not have** raises `ArgumentError`.
  - **Breaking:** the sign-in child refuses to start when an address in `applications` is the application's own
    `address`, since `credential/3` would hand out its own credential as another's.

- **EB3a (#78, #80): renewal.** `Session.actor/2`, and the plug with `assign_actor: true`, renew a credential
  good for less than 30 seconds through EHOS with `Oidcc.Token.refresh/3`. The refresh token is rotated, and the
  newest ID token is kept.
  - **One renewal per session:** a lease on the session's row, taken by one statement on the database's clock
    for 30 seconds, longer than a holder can spend before writing, and released with the write.
    - While it is held, another request uses a credential still unexpired; an expired one waits, for at most 15
      seconds.
    - A lease never released by its holder ends the session instead of being taken over, since that holder may
      have presented the refresh token.
  - **No transaction is held across the call to EHOS.** The call ends after 10 seconds.
  - **What is checked before a renewal is stored,** as the callback checks a sign-in:
    - the credential, by `verify/2`, and of the session's person;
    - the ID token's `sid` and `auth_time`, the sign-in's;
    - a stored expiry past the 30-second margin, bounded by the credential's own `exp`.

    A refusal of `verify/2` for keys this application does not hold yet (`:unknown_key`, `:no_keys`) keeps the
    renewal.

    The callback checks the margin and the `exp` bound too.
  - **What a failure leaves:**
    - `invalid_grant`: the session ends.
    - A timeout, a reset or an error response: the refresh token is kept, the held credential is used while
      unexpired, and the session's other requests do not call EHOS again for 5 seconds.
    - A 2xx response that cannot be used, or that `oidcc` refuses or raises on: the session ends, since the
      rotated token is lost.
    - A lease lost before the write: the session ends.
  - **Keys:** an ID token signed with a key the sign-in child does not hold yet makes it refetch EHOS's keys once.
  - **New refusals:** `{:error, :ehos_unavailable}` and `{:error, :renewal_busy}`. The plug answers both with 503.
  - **Changed:** an expired credential is no longer a redirect to sign in, but a renewal.

- **EB2b (#78): signing a browser in through EHOS and out.**
  - **`EhOsContract.Auth.SignIn.Router`**, forwarded at `/auth/ehos`:
    - `GET /sign-in` redirects to EHOS with PKCE, and answers 503 while EHOS cannot be signed in with;
    - `GET /callback` checks EHOS's `iss`, exchanges the code with `private_key_jwt` only, writes a new session
      and returns to a local `return_to`;
    - `POST /sign-out`, behind CSRF protection, ends the session and redirects to EHOS's end session with
      `id_token_hint` and exactly `address <> "/"`, as EHOS compares it.
  - **`EhOsContract.Auth.Session`**, a plug, lets a signed-in person through with
    `conn.assigns.eh_os_contract_session`. Without a session, or with an expired credential, it redirects a
    browser's navigation to sign in and answers 401 otherwise; any other refusal is 401. With
    `assign_actor: true` it also sets `conn.assigns.eh_os_contract_actor`.
  - **The callback** verifies the credential before signing anyone in, ends the session a signed-in browser
    had, and starts the Plug session empty.
  - **`Session.actor/2`** takes a connection or a LiveView's session map, and verifies the person's credential
    as a bearer one.
  - **Exported** from the package's boundary: `EhOsContract.Auth.Session` and `EhOsContract.Auth.SignIn.Router`.

- **EB2a (#78): where a person signed in through EHOS is kept.** **Migration version 3**: a host adds a
  migration calling `EhOsContract.Auth.Migrations.up(version: 3)`.
  - **Two tables:** `eh_os_contract_auth_sessions` (the browser token's SHA-256, `subject`, `sid`, `auth_time`,
    the lease columns) and `eh_os_contract_auth_session_credentials` (one row per application's address).
  - **Encryption:** the refresh token, the ID token and every credential are stored encrypted with
    XChaCha20-Poly1305. The key is derived from `secret_key_base`, and each ciphertext is bound to its row and
    column. A value that does not decrypt, under a rotated `SECRET_KEY_BASE` for one, ends that session.
  - **Pruning:** sessions past twelve hours from `auth_time` are deleted by the next sign-in, with no job.
  - **`EhOsContract.Auth.SignIn.client_context/1`:** the context `oidcc` calls EHOS with, built from what the
    child holds and the client's key.
  - **The client secret** is now random, made at each start, and never inspected (S6).

- **#83: `ehos.yaml/v2` is read, and its `sign_in` goes into the manifest**.
  - `EhOsContract.Auth.EhosYaml.read/1` takes v1 and v2, each against EHOS's own schema, copied unchanged.
  - **Beside the schema,** as EHOS checks it, `sign_in` is refused without an entry `web` with `public: true`,
    and when its `applications` name the file's own `application`.
  - `mix eh_os_contract.manifest` carries `sign_in` as written, `{}` included, with `ehos_yaml: "ehos.yaml/v2"`, and
    refuses `applications` that name the application it finds.
  - A file whose `schema` is neither version is refused with both named.

- **EB1 (#78): `EhOsContract.Auth.SignIn`, the application's client for signing people in through EHOS**
  (EHOS's sign-in, with OpenID Connect).
  - **Configuration:** a child for the supervision tree, configured by `config :eh_os_contract_auth, sign_in:`
    with `client_id`, `client_key_file`, `address`, `secret_key_base` and `applications`.
  - **What it refuses at boot,** with no secret in the message:
    - a key file that is not exactly the private Ed25519 JWK EHOS gives, a PEM included;
    - an address that is not `https://<host>`;
    - an issuer that is not https;
    - a `secret_key_base` shorter than 64 bytes.
  - **What it holds:** EHOS's discovery document and keys, fetched by the package's own transport, the one
    `oidcc` uses too. That transport goes over https only, follows no redirect, reads at most 64 KiB and ends a
    call after ten seconds.
  - **While EHOS is down:** the child retries from one to thirty seconds and never stops the application.
  - **`provider/1`** refuses a document that lacks the `iss` parameter, PKCE with `S256`, `Ed25519` ID tokens
    or `private_key_jwt`, and one that allows a symmetric ID token algorithm.
  - **New dependencies:** `oidcc ~> 3.9` and `oidcc_plug ~> 0.5.1`. **The package now needs OTP 27.**
  - **Sign-in itself comes later:** the routes, the session and renewal are EB2 and EB3.

- **EH2: `EhOsContract.Auth.EhosYaml.read/1` reads `ehos.yaml` as EHOS reads it**, for the
  manifest v2 to carry its keys unchanged. It refuses what YAML can say and JSON cannot — an anchor or an alias, a
  tag, a directive, a key given twice, a key that is not a string, a second document, `.inf`, an escape past Unicode's
  last code point — and resolves plain
  values by YAML 1.2's core schema, so `yes` is a string, refusing a node `config :yamerl, node_mods:` adds. It keeps
  EHOS's bounds: at most 64 KiB, 256 of `[` and `{`, 16 levels of nesting and 256 entries in a list. Each reason has
  the value's path in EHOS's notation, and its line when it is known. New dependencies: `yamerl` and `jsv`, the reader and the validator EHOS uses, both `runtime: false`:
  `ehos.yaml` is read for `mix eh_os_contract.manifest` (EH3), in the application's CI, so neither starts with the
  host or goes into its release. yamerl is held to 0.10.x, whose tokens and nodes the reader matches.

- **EH2: a file that reads is validated against EHOS's own JSON Schema of its version**, copied unchanged into
  `priv/schemas/ehos.yaml/v1.json` (EHOS's file, as of 1 October 2026) and carried in the package. A file without `schema`,
  or with a version the package has no copy of, is refused before any schema reads it; `EhosYaml.versions/0`
  lists those it has. No default is filled in. The rules EHOS checks beside its schema, such as unique names and
  ports in `serves`, are left to EHOS.

- **`mix eh_os_contract.manifest --output PATH`** writes the selected domain's human command
  capabilities and roles as strict `ehos.manifest/v1`. `EhOsContract.Auth.Manifest.build/2` is the same
  projection as data. System actors and actors with no command capability are not roles; query and record
  capabilities wait for a later EHOS manifest schema instead of appearing under fields v1 would reject. If
  two registered modules expose the same public domain name, `--domain` refuses the ambiguity and names both
  modules instead of silently taking the first scan result.

- **The package** (contract v2 §16; the credential's form and the key store as EHOS decided them). `EhOsContract.Auth.verify/1,2`
  turns an EHOS credential — a JWT signed with Ed25519 — into an `EhOsContract.Actor`, or refuses
  it with `:expired`, `:unknown_key`, `:bad_signature`, `:wrong_audience`, `:wrong_issuer` or
  `:no_keys`. `EhOsContract.Auth` is a child for the application's supervision tree that keeps
  EHOS's public keys: loaded from `eh_os_contract_auth_keys` at start, fetched from the JWKS every
  five minutes and early on an unknown `kid`, at most once every thirty seconds, and unchanged by a
  failed fetch — and a redirect, a body over 64 KB or more than 16 keys is a failed fetch. The key set
  must come over `https` (`http` only for `localhost`), or the boot fails. A credential whose `exp` is
  more than fifteen minutes away, or whose header carries `crit`, is `:bad_signature`.
  `EhOsContract.Auth.ready?/0` answers whether any key is held, for the host's
  health check. `EhOsContract.Auth.Migrations` creates the table.

- **`EhOsContract.Auth` is an `EhOsContract.Authorizer`** (`config :eh_os_contract, authorizer:
  EhOsContract.Auth`): `EhOsContract.Authorizer.check/2`'s answer, and one row per decision in
  `eh_os_contract_auth_decisions` — subject, kind, capability, contract and version, the scope
  dimension and value, `allowed` or `refused`, the reason. Migration version 2 creates the table.

- **`EhOsContract.Auth.Plug`** verifies a bearer credential in front of `EhOsContract.Plug`, and
  answers 401 with `no_credential` or the reason `verify/2` refused it.

- **`EhOsContract.Auth.Testing`**: `credential/3` signs with a test key pinned in the running key
  store (`EhOsContract.Auth.Keys.pin/2`), and `assert_every_entry_refuses/3` calls a host's entry
  point for every capability its contracts declare with a credential that lacks it.

### Changed

- **Breaking:** **eh-os-contract#180: the application refuses to start when no domain of its contracts has its name in EHOS,
  or when another domain publishes.** `EhOsContract.Auth.child_spec/1` compares the application in the configured
  `audience` (`"clinic/prod"`, the part before the `/`) with the `name:` of the domains that have contracts in
  `config :eh_os_contract, applications:`. One of them must equal it exactly, and every other one must declare no
  `publish` in any of its contracts. Every name the application publishes begins with its domain's name, and EHOS
  lets an application publish only under the name it registered; a domain that publishes nothing sends
  no name to anyone. A domain named `:my_shop` does not match `"my-shop/prod"`: EHOS never names an application
  with `_`, the manifest generator refuses such a domain, and the message advises renaming it to `:"my-shop"`. The
  check runs whenever the child starts, which already requires an `audience`. An `audience` that is not
  `<application>/<environment>` with both parts non-empty (`"clinic"`, `"/prod"`), one whose application is not a
  name EHOS gives, and a contract whose domain is not loaded, are refused too.
  - **Action:** a host whose domains' names all differ from its application's name in EHOS either renames the
    domain that publishes, which renames every event and every stored contract id, so the event log starts again,
    or has EHOS register the application under that domain's name; a domain named with `_` has only the rename. A host with a second domain that publishes moves
    that domain's contracts to an application of its own, or removes its `publish`.

- **Breaking:** **#178 (plan DD, ID4): a decision names the contract by its `id:`.** `eh_os_contract_auth_decisions.contract`
  holds `"clinic.visit_settlement"` where it held `"Clinic.Contracts.VisitSettlement"`, as every row of the engine
  does from ID4, so moving a contract's module no longer splits its authorization history. It comes from
  `EhOsContract.Authorizer.Request.contract_id`, new and set by the engine on every request, so this package needs
  an `eh_os_contract` from #178 on: against an older one every `authorize/2` raises.
  - **Breaking:** rows written before name the module. The decisions table is the authorization audit trail and
    survives the engine's reset (ID3, ID4): keep it, and read the two forms apart, or map each module to its id
    with one `UPDATE` per contract.

- **#71: `refresh_every:` and `refetch_at_most_every:` below five seconds are refused at boot**, by
  `EhOsContract.Auth.child_spec/1` and `EhOsContract.Auth.Keys.start_link/1`, as is a value that is not whole
  milliseconds, and both intervals now count from the end of the fetch before, not its start. A shorter interval,
  or one counted from the start, let fetches follow one another, each asked for by an unknown `kid`. The defaults
  are unchanged.

- **EH3: `mix eh_os_contract.manifest` writes `ehos.manifest/v2`, and v1 is gone** (EHOS deploys only
  v2). The task reads the project's `ehos.yaml` (`--ehos-yaml` names another), refuses it with every reason as EHOS
  would, and writes it extended with `application`, `offers` and `engine`: every key but `schema` unchanged, `schema`
  as `ehos_yaml`, no default filled in. `offers` holds v1's capabilities and roles. `contracts` is not written while
  EHOS counts it in the authority digest. **`--domain` is removed:** a project with more than one
  domain names the image's in `ehos.yaml`, as `application: <name>`. A domain whose `name:` EHOS does not take for an
  application — with `_`, longer than 63 characters, or `ehos` — is refused, with the name to use. A key of
  `ehos.yaml` the generator writes is refused rather than overwritten, as agreed with EHOS.
  A command or a role's actor past 63 characters, or with an empty label, is refused, each named: the engine takes
  them, EHOS does not. Only domains with contracts are counted when `ehos.yaml` names none.
  `EhOsContract.Auth.Manifest.build/3` takes the read `ehos.yaml`, the domains and the contracts; `build/2` is gone.

- **E12c: `assert_every_entry_refuses/3` asks for no entry for `<name>.subscribe`.** The engine derives that
  capability for an event a contract consumes from another application and a policy handles; it is the
  application's, in no person's credential, and has no door. A map that names it now fails the check as a key
  the contracts do not declare.

- **E11: the manifest reads `EhOsContract.Registry.contracts/0`**, the engine's one list of contracts from its
  0.3.0; `Manifest.build/2` raises "has no contracts" for a domain with none.

- **`cacertfile:` or `cacerts:` names an internal certificate authority, in place of
  `req_options:`**, which is gone. `req_options` handed the host all of Req's options, so
  `connect_options: [transport_opts: [cacertfile: …]]` dropped the fetch's two-second connect
  timeout to Mint's thirty seconds, and `redirect: true` or `verify: :verify_none` quietly undid
  what the key set is trusted by. The fetch's options are now the package's, with the host's
  authority beside the two seconds. An option the key process does not take — `req_options:`
  among them — fails the boot. `url:` in `EhOsContract.Auth`'s child options, which replaced the
  address after its https check, is refused, and `EhOsContract.Auth.Keys.start_link/1` checks
  the address itself, so a key process listed directly is held to https too. `plug:`, for tests,
  needs `config :eh_os_contract_auth, pin_keys: true`.

### Fixed

- **eh-os-contract#186 (plan DD, P1b): a capability names a process only when its contract has one.** The
  manifest generator stopped with an error on a contract without a process; it now leaves `"process"` out of that
  contract's capabilities. EHOS keeps the field optional and reads it nowhere.
  - **Note:** until EHOS takes `process` out of its authority digest, the first deploy in which a
    capability loses its `"process"` counts as an authority change and needs `ehos.application.register`. Nothing
    in this release removes one; a contract that later drops its process does.

- **#66: a scope value the decisions table cannot hold is recorded as its digest.** A value as sent that holds a
  NUL (`%00` in a query string, JSON's `"\u0000"`), is not valid UTF-8 (from a caller of `call/3` or `dispatch/3`
  directly: Plug refuses it in a query string), is past 256 bytes, or starts `sha256:` is written to
  `eh_os_contract_auth_decisions.scope_value` as `sha256:<hex>`. Until now Postgres refused the insert, and any
  holder of a credential could turn a refusal into a 500. The decision is `check/2`'s as before, and every other
  value is recorded as it was asked for.
  - **Changed:** a credential whose `sub` holds a NUL is `:bad_signature`. No text column holds it, and the
    subject names the actor in every row.

- **#71: `EhOsContract.Auth.Keys.refresh/1` answers instead of exiting** when the key process does not answer in
  ten seconds (`{:error, :timeout}`) or is not running (`{:error, :not_running}`).

- **#71: the key process waits for a locked `eh_os_contract_auth_keys` at most a second.** Reading and writing
  the table run with Postgres's `statement_timeout` of one second, which ends a wait for a lock too, and the client
  gives up on any call after two; a fetched key set goes into memory before the table. A table held by a migration
  or `VACUUM FULL` no longer keeps the start, or the early fetch a new `kid` asks for, past the ten-second call: the
  read or write fails, is logged, and the keys from EHOS are in force anyway.

- **`up/1` and `down/1` run what the host's migration queued before them first**, as the engine's do: a
  `CREATE SCHEMA` queued ahead of them left the version to be read in `public`, and with `search_path:
  "ledger, public"` nothing was created in `ledger`.

- **The tables work in a schema other than `public`** (issue #51; EHOS gives each application a schema of its own).
  `EhOsContract.Auth.Migrations` read and wrote its version on `public.eh_os_contract_auth_keys` by name, and
  in a schema of the application's own failed or, where `public` had the tables, created nothing. It now
  reads it in `current_schema()`, where the tables are created, as the key store and the decisions table
  already resolved theirs through the connection's `search_path`. The role the application runs as needs
  only `SELECT`, `INSERT`, `UPDATE` and `DELETE` on the tables and `USAGE` on the sequences.

- **A key set fetch that has not finished in five seconds is a failed fetch.** The request timeouts
  bounded each step but not the fetch, so an endpoint sending a byte every few seconds held the key
  process indefinitely: the scheduled refresh stopped, and every credential with an unknown `kid`
  waited the full ten seconds. The deadline is not configurable. An exit or a throw inside the request
  is now a failed fetch too, not a crash of the key process.

### Security

- **The discovery document's endpoints by #89's rule, at the issuer's origin.** A document is held only when each
  endpoint is held to the rule the configured addresses are, and at the issuer's own scheme, host and port, where
  EHOS serves every one. The rule: https, read back as written, a lowercase DNS name, an IPv4 address in its
  dotted form or `::1` as the host, and no user, query or fragment.
  - It covers the browser's authorization and end-session endpoints.
  - It covers **the PAR endpoint**, which `oidcc` posts the client's assertion to whenever the document names one,
    and which was not checked before.
  - The transport holds every call to the same rule, whichever field its address came from.
  - **Breaking:** such a document is not held, and `SignIn.refresh/2` answers
    `{:error, {:endpoints_refused, names}}` in place of `{:not_https, names}`.

- **Breaking:** **#89: addresses are taken only as every parser reads them.** EHOS's rule for its issuer
  (`Ehos.Credentials.check_issuer/1`): the address reads back as written (`URI.new/1`, then
  `URI.to_string/1`), with a lowercase DNS name, an IPv4 address in its dotted form or `::1` as the host, a port
  from 1 to 65535, and no user, query or fragment. It holds for:
  - **the key set's address**, with a path; plain http on `localhost`, `127.0.0.1` and `::1`;
  - **`issuer`**, with no path, in `EhOsContract.Auth.child_spec/1` and in sign-in. The child checks it at boot
    even when `jwks_url` is set, since it is compared with each credential's `iss` as a string; an `issuer:`
    given to `verify/2` or a plug is not checked. Sign-in still takes https only;
  - **sign-in's `address` and the addresses in `applications`**.

  An address of another shape now refuses the boot. One such was `http://evil.example\@localhost/...`:
  `URI.parse/1` read its host as `localhost` and passed the loopback exception, while EHOS and a browser read
  its host as `evil.example`. So is an issuer with a path or a trailing slash, which EHOS never publishes. A
  refused address is shown by its scheme, host and port only, as EHOS shows its own, since a user or a query can
  hold a secret.
