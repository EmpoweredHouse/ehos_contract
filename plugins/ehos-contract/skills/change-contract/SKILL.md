---
name: change-contract
description: Before editing a contract whose units, events or reactions may already have rows in the log — renaming, adding or removing a field, changing a type or an enum, `personal:`, a unit's identity, a process module's `correlate` or `id:`, a promise, a deadline, a command's name or `by:`, a reaction's declaration — classify what the change risks before touching code. The compiler catches one class for free; the rest compiles and still breaks history, because every stored event is decoded again by today's declaration whenever its stream is folded, and only an event's `upcast` steps carry its old rows across a change. Produces a written impact analysis and the smallest edit that satisfies it. Use when modifying a contract that has declarations; not for its first version (see `contract-distillation` and `add-event`) and not for deciding whether something belongs in a contract at all (see `module-boundary-check`).
---

# Changing a contract that already exists

Checked on 30 September 2026 (plan E11e) against the engine's source —
`EhosContract.Codec.decode/4`, `EhosContract.Consumer.decode!/1`, `EhosContract.Deployment`,
`EhosContract.Conformance`, `EhosContract.Subscription` — and `docs/adr/contract-v2.md` §7, §10.6 and
§13. Not yet run on a real change: read what it says against those before trusting it. The upcasts
were added on 17 October 2026 (plan DD, V1, #333), checked against `EhosContract.Upcast` and
`packages/ehos_contract/docs/concepts/units.md`, "An event that already has rows" (after engine
0.13.0, `packages/ehos_contract/docs/event-versions.md`); the schema lock on 17 October 2026 (plan DD, V3, #340, and
V4, #346), against `mix ehos_contract.schema`'s documentation. The rows on what EHOS's reader takes on
16 December 2026 (#808), against `packages/ehos_contract/docs/export.md` and `EhosContract.EiExport`.

**In an application.** This skill is also the `ehos-contract` Claude Code plugin's, which an
application built on EHOS enables. There, the engine's paths below are under `deps/ehos_contract/`,
at the version the application pins: `packages/ehos_contract/docs/contract.md` is
`deps/ehos_contract/packages/ehos_contract/docs/contract.md`. `CLAUDE.md`, `docs/` and `sandbox/`
are ehos-contract's, on [GitHub](https://github.com/EmpoweredHouse/ehos_contract): where
a step names `sandbox/lib/…`, read the application's own `lib/<app>/`, and where it runs the gate
from `sandbox/`, run the application's `mix precommit`.

## Why this runs before the code

The log cannot be edited, only added to, and it is the source of the state: **an old row is read
again, by today's declaration, every time its stream is folded for a decision, every time an ordered
subscription, a process manager or an effect job takes it**. A row that no longer fits is not
skipped: decoding raises "no longer fits". Every command on that aggregate's stream fails — every
decision of a boundary that consults the type, whatever stream the row is in; an ordered
subscription stops at that position, `failing`; an effect job is retried three times and
discarded. A unit with no `evolve/2` never reads its history back, and one whose only catch-all is
`def evolve(state, _), do: state` reads back only the events it has a clause for: an old row of a
type it passes over is not decoded, so it breaks nothing. **An event's `upcast` steps are the one
way to carry old rows across a breaking change**: raise its `schema_version`, and say how a row of
the version before reads in the new one, a field renamed (`rename:`) or given a value it did not
have (`default:`). The rows are never rewritten; each is read through the steps from its own
version up. A change a rename and a default cannot say — a type, one field split in two — takes a
step by a function of the unit's implementation, `upcast from: n, function: :name`, which turns the
stored map of version n into version n + 1's. Whether a field is personal, the unit's identity, and
a field the log tags rows with have no way across: those changes are a new event.
By the time the compiler runs, the file already says whatever it says — which is why the analysis
comes first.

**The schema lock notices a change made without a new version, after the fact.**
`ehos_contract.lock`, beside the project's `mix.lock`, records the fields of every event by its type
and version, and `mix ehos_contract.schema --check` fails when a recorded version's fields differ
so that an old row would not read, naming the field (`courier was added, [type: :string], and is
required`), and when it records an event no contract declares any more, renamed or removed. A change
old rows still read — an optional field added, a field removed, required made optional, an enum
member added, `:integer` to `:decimal`, `:id` to `:string` — it records in place, keeping a removed
field marked so that a field declared again under its name is held to what old rows hold. A raised
version's steps must cover each other change: `rename:` a renamed field, `default:` a new required
one, `function:` anything else. A field turned personal or not, sealed by another identifier,
personal and changing its type otherwise than in place (an `:integer` made a `:decimal` still
reads), holding personal data and changing its shape, a required personal
field old rows may lack (at any depth), or newly tagged by the log, it refuses even with a step. It
cannot say whether old rows exist, so its refusal starts this skill's analysis rather than settling
it: raise the version with its step, or,
when the count below is zero in every environment, `mix ehos_contract.schema --forget TYPE` records
the new fields in place of the old. It drops the versions from the declared one up and keeps those
below, whose rows a log may hold; of an event no longer declared it drops every version.

## What the compiler already catches

`packages/ehos_contract/docs/refusals.md` is the complete list with codes (an engine released before that page has the list in `packages/ehos_contract/docs/contract.md`, "What will not compile").
The ones a change most often trips, so you know not to reason about them:

- a reference to what the change removed — `emits:`, `rejects:`, `handles:`, `consults`, a promise's
  events, a scenario's data (`A1`, `A3`, `P1`, `A4`, `R5`, `S3`–`S5`);
- a sibling that uses a field the change removed or retyped in `correlate`, `match` or `include`
  (`X6`), and every implementation that matches on the changed struct, since expanding a struct is a
  compile dependency (§7);
- an invariant without a `rejected` scenario (`S8`).

Everything in the table below compiles.

## The table

"Seen" says whether the next deploy's `EhosContract.Deployment.diff/2` names it. Every declaration
has its own digest there (`declarations: added / removed / changed`, keyed `"<kind>:<name>"`), and
any edit to what the contract allows moves the contract's version. Its words do not: a label, a
`source:`, a scenario's description and the domain's glossary have their own digest, and an edit to
them alone is named under `words`, with `agreement_changed: false`. The diff is only as good as its
rows: before `declaration_digests` were recorded it answers `:not_recorded`.

| Change | Seen | What it does to history |
| --- | --- | --- |
| A label, a `description:`, `source:`, a scenario's description, a term of the glossary | `words` | Nothing functional, and no new version: no event is stamped differently and no read model rebuilds. |
| What a contract or its domain opens to an AI assistant: `exposure/1`, `guidance/1`, `confirm?/1` of `EhosContract.Assistant` | — | Nothing in the log, and no new version: the callbacks are code, not the model. But a capability that opens, or stops asking for confirmation, is a new way for an assistant to act for a person: in EHOS it is a widening that a promotion's approver sees. A domain's answer changes every contract that does not answer for itself. `mix ehos_contract.assistant` writes what is open; compare it before and after. An engine of 0.19.0 or older has no `EhosContract.Assistant` and no `description:`. |
| `ei:` on a read model, a field or a domain value; a read model's `title:` or `date:`; an entity's `subject:` | — | Nothing in the log, and no new version of a contract, so no read model rebuilds. `ei:`, `title:` and `date:` are in no digest. An entity's `subject:` is in its domain's, so it moves the version of the domain's model, which no deployment records. They change what EHOS's reader takes from its next page, except a change between `ei: :document` and `ei: :transcript`: it changes no page and starts no new read, only the view's `medium` in the export document. What EI took before stays in EI: a field blocked later is not erased there by the block. A mark that lets more leave, `ei: :allowed` or a read model that gains `ei:`, is a widening the person who approves the export sees in `mix ehos_contract.ei_export`'s document; compare it before and after. A mark that lets less leave can fail the compile of a key field (`P8`). A read model that gains `ei:` needs a `table:` (`P9`), the engine's storage at version 9 and a migration that records its table's changes (`write-reaction`). One that loses it, with its `title:` and `date:`, stops leaving with the next deployment, and its table keeps the record, with its triggers, until a migration calls `EhosContract.Migrations.unrecord_changes/2`. An engine of 0.24.0 or older has none of them. |
| `subject:` moved from a field whose value is made of fields to the field of that value that identifies the subject, which an engine newer than 0.24.0 asks for (`X3`, `F5`) | `changed` where the outer mark was in a contract | No row is read differently: the outer mark sealed nothing. A read model or a process manager that has the field, or that takes an event with it, is `stale` and rebuilt; a read model without `reset/0` stays stale. The lock holds a value by its shape, each field's `subject:` included. So when the value's own field gains the mark, every event that holds the value is recorded again by `mix ehos_contract.schema`, and every publication that carries it needs a new `version:`, which its subscribers move to: also those that never had the outer mark. Look for them before you upgrade. |
| A field of a read model typed `:id` given a referent, `{:id, :entity}` | `changed` | The read model is `stale` and rebuilt through its `reset/0`. EHOS's reader sees the field's pseudonym change, from `untyped:id` to the referent's subject's, or to none when the referent names no subject, and the read model's `format` change, so a scan under way restarts (409). |
| A new unit, command, event, reaction, read model | `added` | Additive. A new policy starts at the head and does not react to history; a new ordered read model projects it from position 0 (`write-reaction`). |
| A new **optional** field on an event | `changed` | Compatible: old rows read back with `nil`. |
| A new **required** field on an event | `changed` | **Every old row of that type fails to decode** (`:required`), with the consequences above. With history: raise `schema_version` with `upcast from: n, default: [field: value]`, make it optional, or a new event. A personal field takes no default, nor does a field the log tags rows with — a required, non-personal `:id`, date or timestamp, or a domain value resting on one (`U3`). |
| A field of an event renamed | `changed` | Old rows hold the old name, so the new one reads as missing: a required one fails to decode. With history: raise `schema_version` with `upcast from: n, rename: [old: :new]`. A personal field may be renamed: its sealed value opens under the old name. The unit's identity may not, nor may a rename land on a field the log tags rows with: old rows keep their tags under the old name, and a boundary or a process finding rows by it would miss them (`U3`). That change is a new event. |
| `schema_version` raised | `changed` | Every version below it needs its step (`U1`), empty when the fields kept their shape. A row is read through the steps from its own version; a row of a newer version than the code declares is not read at all, and its readers wait. |
| A field removed from an event | `changed` | Old rows still decode — an undeclared key is ignored on read. Personal values stay sealed in the log until their subject is erased. |
| A field's type changed; an enum member removed | `changed` | Old rows fail to decode (`:type`; a member the contract no longer declares does not fit) — unless every stored value also fits the new type: `:integer` to `:decimal`, `:id` to `:string`, a value of the same base type. Adding an enum member is compatible. With history: raise `schema_version` with `upcast from: n, function: :name`, a function of the unit's implementation that converts the stored value. |
| `personal:` added to, or removed from, a field | `changed` | Old rows fail to decode: clear text where a sealed value is expected, or the reverse. |
| An event renamed, removed, or moved to another contract | `removed` + `added` | The log stores the type as `"<contract id>.<event>"`. Folding a stream that holds the old type raises ("declares no event of type"); the report loses its runs. An event a person records has a capability, `<domain>.<event>`, and a rename withdraws its grant (see the command row). |
| The contract's `id:` changed | `removed` + `added` | Every event type is `"<id>.<event>"`, so a new id renames every type the contract records: folding a stream that holds the old types raises, and the report starts from nothing. Every row and key names the id too (plan DD, ID4, #178): subscriptions, process managers and their timers, relays and inboxes (an inbox's durable consumer on the bus), reaction and idempotency keys and queued effect jobs are left behind under the old one. With history: do not, or reset the engine's schema (#173, #178). |
| A unit renamed | `removed` + `added` | An aggregate reads its stream by id, the unit's name and its key values: old streams are left under their old ids, and the unit decides from an empty state — silently. A boundary reads by types and tags, not by its name. |
| A unit's `identity` changed | `changed` | For an aggregate, the same as a rename: new stream ids, an empty state. For a boundary, it now reads what the new tags select. |
| An identity field typed `:id` now typed by a domain value resting on `:id` | `changed` | Stream ids, tags and the lock stay as they were. History is not held to the value's invariants, but a command for a unit whose key breaks one is now refused, so a unit keyed badly before takes no command again. Look at the keys in the log first. |
| The contract module renamed | — | Rows and keys name the contract's `id:`, not its module (plan DD, ID4, #178), so its history stays. What still names the module: the conformance wire and the dashboard's APIs, until P1a. Implementations point at the contract by module, so they are renamed with it. |
| A process module's `correlate` | `changed` | Runs are computed at append and stored; old events keep the runs they were given. A report across the change counts two keying schemes as one. |
| A process module's `id:` changed | `removed` + `added` | The deployment record keys a module by its `id:`, so the diff shows a new process and an old one no longer recorded, not a change. Its runs are filed under the id too: a new id starts every run afresh, the report counts nothing before the change, and a promise opened under the old id is never judged. With history: do not. |
| A new invariant or constraint | `changed` | History is never checked against it; a command that passed before may now be refused. `S8` asks for its `rejected` scenario. |
| A new invariant of a domain **value** | the domain's | History is not held to it, but a policy or a process manager that builds a command from an old event's value is refused, and the refusal rolls back the command that set it off, or stops an ordered consumer at that event (§6, D9). Look at the values in the log first. |
| A promise's `from`, `eventually`, `within`, `or_else` or `waits_on` | `changed` | The report splits the runs judged under the earlier declaration from the deploy that changed it (`under_earlier_declaration`, `declaration_changed_at`). `unverified` and `source` do not move that boundary. |
| `deadline` | `changed` | No boundary: every past run is judged by the new number. Bound a report across the change by the deploy date. |
| A command's `emits:`, a reaction's `handles:` or `issues:`, a timer | `changed`, paths | The declared paths change: a path removed stops being counted untraversed, a new one starts at zero runs. |
| A process module's stages | `changed` | Nothing in the log. Their order decides which runs the report counts as out of order, and which reaction `backward-edge` warns of: one to an event of a later stage issuing a command whose events sit in an earlier one. |
| A `lifecycle` added to an aggregate with history, or its transitions changed | `changed` | Nothing is rewritten, and nothing fails to read: the status is computed from each stream's event names whenever it is read, by today's graph. A stream whose history does not fit — events before an `initial` one, a move the graph does not allow — keeps the status where the graph leaves it, and the conformance report (from LC3, #99) counts those events as undeclared, so the first report after the deploy shows the old history there. A command with a new `from:` may now be refused on aggregates that stand where the old code let it through. A new state field named `:status` is refused (`T1`): the status takes it, so drop the one `evolve/2` kept, and every pattern in the decider that read it now reads the engine's. |
| A read model's or a process manager's declaration, or the events it takes | `changed` | Its subscription is `stale`. A read model is rebuilt through its `reset/0`, and without one it stays stale; a process manager is rebuilt at boot, since the library owns its table. A read model with a `table:` reads its rows through `Row`, so a member removed from an enum it holds, or a field whose type changed, cannot be loaded from the rows written before: every query over it raises until the rebuild rewrites them. Change the migration with the declaration, and rebuild before the deploy serves queries. |
| A command renamed, or its `by:` changed | `removed` + `added`, or `changed` | Commands leave no payload in the log, so history is untouched — but a command a person may issue has a capability, `<domain>.<command>`, which EHOS grants to roles. A rename withdraws a grant every role has today; a changed `by:` changes who is given it. Host-visible: to the user first. |
| A `:system` actor that loads sample data made the domain's `:seed` (the engine's release after 0.16.0; before it, the seed stays a `:system` actor in each `by:`) | the domain's, and `changed` for each contract that named it | The seed's earlier commands replay: its label stays `system:<name>`, so each idempotency key still finds its row. Remove it from every `by:` and `recorded_by:` (`mix ehos_contract.check` names each, `seed-actor-in-by`) and put what it must not issue in its `not_seeded:`. Each person's command not in that list is now seeded, in every scope. Dispatch now refuses it a query, a declaration no person may use and a command with `actor_is`, so a seed step that issued one fails. A `Supplier` or an `Entities` with no clause for `:seed` raises. Events it recorded before keep a version that declares the actor `:system`. |
| A `:system` actor for previews in the `recorded_by:` of an inbound event, moved to the seed's `records:` (the engine's release after 0.22.0) | the domain's, and `changed` for each contract that named it | Remove the actor from the event's `recorded_by:` and list the event, with why, in the seed's `records:`. The log labels the seed `system:<name>`, so a fact replays to its earlier row only if the seed has the name the `:system` actor had. If the domain has no seed yet, give it that name. If the seed already has another name, the moved facts do not replay: the log finds an idempotency key only under the label that sent it, so each preview records them again. Rename the seed, or accept the second recording. `mix ehos_contract.check` refuses a listed event that a person may record, or whose `depends_on:` names no `:inbound` external system (`seed-records-unfit`). |
| The engine's release after 0.22.0 taken by an application with a `:seed` | none | Dispatch refuses the seed `:outside_seed_run` unless EHOS marks the process as the seed run (`EHOS_SEED_RUN=true`), or, outside EHOS under Mix in `:dev` or `:test`, `config :ehos_contract, allow_seed: true` allows it. Dispatch refuses the seed in a release EHOS does not run, and under another Mix environment, such as `:prod` or `:e2e`. Put that line in `config/dev.exs` and `config/test.exs` only. EHOS marks the seed run from its release after 0.41.0; on an older EHOS the seed of each preview fails. |
| A required field added to a command | `changed` | No history, but every caller — the host's code, an HTTP client — is refused until it sends the field. |
| A `publish` changed | `changed` | A publication is another application's input. `mix ehos_contract.schema --check` refuses a field removed or changed (its type, whether it may be absent, or the subject it identifies) at the same `version:`, and a lower version: raise `version:`, which publishes a new name its subscribers move to. A field added needs no new version. On an engine of 0.18.0 or older nothing refuses the edit, and a changed field is a new `as:` name. A changed `idempotent_on:` changes the key of every message built after the deploy, so an event published again after it — a batch retried across the deploy, a relay reset — can be taken once more under the new key; a redelivery of a message already sent keeps its key. |
| A `publish` renamed or removed, or the domain renamed | `removed` (+ `added`) | The published name is built from the domain's `name:` and the publication's, so either rename is a new name, and `mix ehos_contract.schema --check` refuses the old one gone until `--forget <name>` says no application subscribes to it (on an engine of 0.18.0 or older, `as:` keeps the name and nothing refuses). Its relay's row is keyed by the declaration's name (`"<contract>:relay:<name>"`), not by its version. Renamed, a new relay starts at the head of the log, and what the old one had not yet published — behind an outage, or with no bus configured — never leaves; the old row stays. Removed and added back later, it finds the old row and publishes everything since. Removing it stops the event leaving for every subscriber in force: in EHOS that is a breaking change. |
| A `subscribe {namespace, publication, version}` removed, or its policy | `removed` / `changed` | The inbox goes with the last policy that handles it, and so does `<name>.subscribe` unless a policy handles another version of the name; messages the transport keeps for the durable consumer wait unread until the grant is withdrawn. A field a subscriber stops reading changes nothing; one it starts reading must be in the publisher's version in force, as EHOS requires. |
| A `subscribe {namespace, publication, version}` given another `as:` | `removed` + `added` | The inbox is keyed `"<contract>:inbox:<as>"`, its durable consumer's name and the `consumer` of its rows: a new `as:` is a new consumer, which gets only what is published after it subscribes, while what waited for the old one goes unread, and events the old one took are taken again if they come again. Keep `as:` once the inbox has run. |

## Check the data before calling a change free

For every row in the table that says "old rows", count them. The development database is the one to
read (`CLAUDE.md`: never `MIX_ENV=test mix run`):

```bash
docker compose exec -T postgres psql -U eh_os -d ehos_contract_host_dev -c "select type, count(*) from ehos_contract_events group by type order by type;"
```

Zero rows of the type means the change is still additive in fact, and `--forget TYPE` is what
records it in the lock. Anything else is a decision for the
user, with the count: a new event instead of a changed one, an optional field instead of a required
one, or data work written down in the pull request before the change.

**In an application, the development database proves nothing.** The log that matters is that of
every environment the application is deployed to, production's first. Count the rows there, through
whoever may read it, for the affected types alone (`where type in (...)`, which the log's index on
`type` serves) rather than the whole log; until that count is known, treat the change as one that
meets old rows, and write the decision and the data work into the pull request.

## Non-negotiables

- **Work from a diff, not a regeneration.** State the change as "this declaration, this key, old
  value → new value". A rewritten module drops a `source:`, an `unverified: true` or a dated comment,
  and a resolved question quietly reopens.
- **No new key to paper over a missing one.** A category the DSL has no word for is a vocabulary
  decision for the user, with an example.
- **Host-visible shapes go to the user before they change**: a capability, a command's fields, a
  publication, a query's parameters.

## Procedure

1. Write the change as a diff against the committed declaration.
2. Compile. Whatever `packages/ehos_contract/docs/refusals.md`'s codes refuse is answered; fix it or drop that part.
3. Classify every changed key against the table.
4. For each row that touches history, count the rows of the type (above). For each host-visible
   row, ask the user.
5. Write the consequence into the commit message — what changed, what it costs, which deploy draws
   the boundary — so whoever reads a report across it knows.
6. Make the smallest edit, in the existing file.
7. Run `mix ehos_contract.schema`, which records a raised version, and commit the lock with the
   change; then the scenarios of the contract and the gate from `sandbox/`, whose
   `ehos_contract.schema --check` fails on a recorded version changed so that old rows would not
   read, or a raised one whose steps do not cover the change. The scenarios pass
   silently on everything in the table, by construction: they are confirmation, not the analysis.

## Not this skill

Whether the changed model is the right one — that belongs to whoever confirmed the process.
A versioned history of deadlines is not planned.
