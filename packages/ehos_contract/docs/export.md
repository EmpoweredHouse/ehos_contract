# What of a read model leaves for EHOS's reader?

<!-- covers: keys contract.read_model.ei, contract.read_model.title, contract.read_model.field.ei, domain.value.ei, domain.entity.subject -->

EHOS, the platform that hosts the application, has a reader that takes the rows of the
application's read models for EI. This page tells which read models and which fields leave, how
a contract and a domain decide it, and what the compiler refuses. It is for a developer who writes
a read model, and for a person who approves what leaves. [The glossary](glossary.md) defines the
words of the contract.

## What does the reader take?

The reader takes the rows of each read model that has a `table:`, page by page, through the query
`ehos_export` (`EhosContract.EiExport`). It takes nothing else: no event of the log, and no read
model without a table.

- A read model with a `table:` leaves. `ei: :blocked` keeps it in the application.
- A field of a read model that leaves leaves too, unless a rule below keeps it.
- No mark moves the version of a contract. A mark changes only what the reader takes.

## How does a field decide what leaves?

The first rule that applies decides:

1. A field with `ei: :blocked` does not leave.
2. A value of the domain with `ei: :blocked` does not leave, at any depth. A field or a member that
   holds it does not leave.
3. A member of a value with `personal:` does not leave. No mark of the field lets it leave.
4. A field with `ei: :allowed` leaves as it is, also when it is personal.
5. A field with `ei: :ehos_person` holds the id of a person of EHOS, an actor's `sub`. It leaves as a
   pseudonym.
6. A field with `personal:` does not leave.
7. Any other field leaves.

## Which ids leave as pseudonyms?

The application sends each id as it is. EHOS replaces an id with a pseudonym when the export
document marks it, so EI never holds an id of a person. An id leaves as a pseudonym when:

- its field names a subject with `subject:`;
- it refers to an entity whose `subject:` names a subject:

<!-- in: Concepts.Export.Domain -->
```elixir
entity :customer, "Customer", context: :rentals, identity: :customer_id, subject: :customer
```

- its field has `ei: :ehos_person`;
- it is an `:id` that refers to nothing. Nobody said whose id it is, so it leaves as a pseudonym in
  `untyped:id`, one domain for the whole application. The same id has the same pseudonym in every
  read model, so the read models join in EI. Two untyped ids with equal values link too, even when
  one of them holds a person's id that nobody typed. Give it a referent, or `ei: :allowed` to let it
  leave as it is.

An id of a unit, such as `{:id, :rental}`, leaves as it is. The export document lists each one, so
that the person who approves the export sees it.

## What does the compiler refuse?

In a read model that leaves, the compiler refuses
([`P8`](refusals.md#refusals-p)):

- a field that holds free text, a `:string` that is not a code of the domain, without `ei:`. Text
  that a person typed can hold anything. Say what it is: `ei: :blocked`, `personal:`,
  `ei: :allowed` or `ei: :ehos_person`;
- a field of the key that does not leave. The reader could not tell the rows apart;
- a field with `ei: :ehos_person` that holds anything but an `:id` or a `:string`.

The compiler `:ehos_contract` makes these checks. It also refuses 2 read models with one table, and
a title that a document cannot show. An application can compile without that compiler. The export
then applies these rules when it serves a page. A read model that they refuse does not leave, and the
export document gives `"refused"` as the reason. A title that they refuse is not shown. The other
checks of a document apply only when the compiler runs.

## How is a read model read as documents?

A read model with `ei: :document` is also read as documents. A document is a row with its title,
the label of the read model, and each field that leaves with its label. EHOS shows a document to a
person, so the compiler asks more of it ([`P9`](refusals.md#refusals-p)):

- it has a `table:`;
- `title:` names a field that leaves as it is: one value, plain, of no one's personal data;
- each field that leaves has a `label:`;
- no other read model of the domain with `ei: :document` has a key that refers to the same thing.

A reference to the key of another document is shown as that document's title, unless it leaves as
a pseudonym. An enum is shown as the label of its member.

## When does the reader get no page?

The reader gets `503 not_ready` when the read model does not hold its log: it is rebuilt, stale or
failing. An ordered read model with a personal field that leaves gets it too until it has taken each
erasure of the log. A page gets it as `busy` when it waits more than 2 seconds for a lock, or when
its reads take more than 10 seconds. A rebuild of the read model waits until no page reads it. The
reader starts its scan again later.

A read by changes has two more refusals:

- `409 unknown_since`: the record of changes cannot say what changed since the date. Either the
  record begins later, after a `TRUNCATE` or after 14 days, or the date is later than any date that
  the application gave out. A restore from a backup gives such a date. The reader then reads the
  view whole. A date later than any date given out also starts the record again.
- `400 invalid_since`: a `since` that is not an RFC 3339 instant, a `since` beside a `cursor`, or a
  `since` with `kind=documents`.

What the application erases stops leaving: a page shows a row as its read model holds it after
`forget/2`. What EI took before stays in EI, which erases nothing.

## What does the table of a read model that leaves keep?

The reader can take only the rows that changed since its last read. For that, the table of each
read model that leaves keeps a record of changes:

- the column `ehos_changed_at`, the time of the last insert or update of the row;
- the key of each row that left the table, with the time it left, in `ehos_contract_removed_keys`.

The database writes both, with triggers. The read model's projection writes no date, and a change
that a person makes in SQL is dated too. `TRUNCATE` starts the record again, so the reader then
reads the table whole.

`mix ehos_contract.gen.migration` adds the record to the migration of a new table. For a table that
exists, `mix ehos_contract.gen.migration --all` writes a migration that calls
`EhosContract.Migrations.record_changes/2`. Both need the engine's storage at version 9.
`EhosContract.Testing.assert_read_model_tables/1` fails for a read model that leaves and has no
record.

<!-- not compiled: a migration of the host -->
```elixir
def change, do: EhosContract.Migrations.record_changes(:loans, key: [:loan_id])
```

## How does the reader read only what changed?

The reader reads a view whole the first time. After that, it reads only the rows that changed since
its last read, and the keys of the rows that left the view.

1. Read the `read_at` of the first page. Each page of one read gives the same date.
2. On the next read, send that date back as `since`, on the first page only:

   ```text
   GET <mount>/queries/ehos_export?view=loans&since=2026-12-22T09:10:00.123456Z
   ```

3. Read each page. It holds each row whose last change is at or after `since`. Its `removed` holds
   the key of each row that left the view since then. Rows and keys come in one key order, and
   `limit` counts both.
4. On a later page, send only the `cursor`. The cursor carries the date.

The result: the reader writes each row by its key, and deletes the row of each removed key. Its
copy then equals the view.

Every change that committed before the first page of a read is in that read or in an earlier one.
A change that commits while the read runs is in that read or in the next one. The application
dates each row when the row is written, not when its transaction began. The first page waits, for
up to 2 seconds, until no other transaction is writing to the table. It never makes a writer wait.

`read_at` is `null` when the application has no date to give, and only in a whole read:

- the table keeps no record of changes;
- the read runs inside a caller's transaction;
- another transaction was writing to the table for all of the 2 seconds.

A read by changes gets `503 not_ready` with the state `busy` in the last case. The reader asks
again later, and loses nothing: its date stays where it was.

The application keeps the key of a removed row for 14 days. The first page of each read deletes
the older keys. A writer that turns the triggers off, such as `pg_restore --disable-triggers`,
writes no dates. Read the view whole from time to time to take what such a writer changed.

## What does the export document say?

`mix ehos_contract.ei_export` writes the document `ehos.ei_export/v1`. For each read model of the
domain, it says whether the read model leaves and why not. It gives the schema of each field that
leaves, and the pseudonym of each id. EHOS reads it when a person approves the export.

```bash
mix ehos_contract.ei_export --domain export_page
```

## An example

A tool rental keeps its rentals by depot, with the customer who referred the renter. The
customer's name is personal. The note is free text that the shop keeps. A depot is read as a
document, with its name as the title:

```elixir
defmodule Concepts.Export.Domain do
  use EhosContract.Domain, name: :export_page, language: :en

  subdomain :core, "Core", type: :core
  context :rentals, "Rentals", subdomain: :core
  actor :clerk, :human, "Clerk"
  subject :customer, "Customer"

  value :shop_note, :string, ei: :blocked

  entity :customer, "Customer", context: :rentals, identity: :customer_id, subject: :customer
  entity :depot, "Depot", context: :rentals, identity: :depot_id
end

defmodule Concepts.Export.Contracts.Rentals do
  use EhosContract.Contract,
    domain: Concepts.Export.Domain,
    context: :rentals,
    id: "export_page.rentals"

  aggregate :rental, "Rental of a tool" do
    identity :rental_id

    command :rent_tool, "Rent a tool", by: :clerk, emits: :tool_rented do
      field :depot_id, {:id, :depot}
      field :depot_name, :string
      field :customer_id, :id, subject: :customer
      field :customer_name, :string, personal: :customer_id
      field :referred_by, {:id, :customer}, optional: true
      field :tool, {:enum, [:drill, :saw, :ladder]}
      field :note, :shop_note
    end

    event :tool_rented, "Tool rented" do
      field :depot_id, {:id, :depot}
      field :depot_name, :string
      field :customer_id, :id, subject: :customer
      field :customer_name, :string, personal: :customer_id
      field :referred_by, {:id, :customer}, optional: true
      field :tool, {:enum, [:drill, :saw, :ladder]}
      field :note, :shop_note
    end
  end

  read_model :rentals, "Rentals",
    projects: :tool_rented,
    table: "export_page_rentals",
    key: :rental_id do
    field :rental_id, {:id, :rental}
    field :depot_id, {:id, :depot}
    field :customer_id, :id, subject: :customer
    field :customer_name, :string, personal: :customer_id
    field :referred_by, {:id, :customer}, optional: true
    field :tool, {:enum, [:drill, :saw, :ladder]}
    field :note, :shop_note
  end

  read_model :depots, "Depots",
    projects: :tool_rented,
    table: "export_page_depots",
    key: :depot_id,
    ei: :document,
    title: :name do
    field :depot_id, {:id, :depot}, label: "Depot"
    field :name, :string, ei: :allowed, label: "Name"
  end
end
```

The reader takes from `rentals`:

| Field | Leaves |
| --- | --- |
| `rental_id` | as it is, listed as the id of a unit |
| `depot_id` | as it is |
| `customer_id` | as a pseudonym of the subject `customer`: its field names it |
| `referred_by` | as a pseudonym of the subject `customer`: the entity `customer` names it |
| `customer_name` | no: personal |
| `tool` | as it is: an enum, not free text |
| `note` | no: its value is `ei: :blocked` |

A document of `depots` has the depot's name as its title. When a document of another read model
refers to a depot, it shows the depot's name.

## Next steps

- [Write a read model and its query](read-models.md): the table and the module of a read model.
- [How does the engine keep and erase personal data?](personal-data.md): subjects and erasure.
- [What are actors, values, entities and external systems?](domain-data.md): values and entities.
