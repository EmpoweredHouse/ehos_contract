# What of a read model leaves for EHOS's reader?

<!-- covers: keys contract.read_model.ei, contract.read_model.title, contract.read_model.date, contract.read_model.field.ei, domain.value.ei, domain.entity.subject -->

EHOS, the platform that hosts the application, has a reader that takes rows of the application's
read models for EI. It takes only the read models that a contract marks with `ei:`. This page tells
how to mark one, which of its fields leave, and what the compiler refuses. It is for a developer who writes
a read model, and for a person who approves what leaves. [The glossary](glossary.md) defines the
words of the contract.

## What does the reader take?

A read model leaves only when its contract marks it. The mark says how it leaves:

| Mark of the read model | What leaves |
| --- | --- |
| `ei: :rows` | its rows |
| `ei: :document` | its rows, and each row also as a document that is a written text |
| `ei: :transcript` | the same, for a document that is what people said, written down |
| none | nothing |

- A marked read model needs a `table:`. The compiler refuses one without
  ([`P9`](refusals.md#refusals-p)).
- The export document and the query do not name a read model without a mark.
- A field of a marked read model leaves, unless a rule below keeps it.
- The reader takes no event of the log.
- No mark moves the version of a contract. A mark changes only what the reader takes.

An application that marks no read model lets nothing out, and its team has nothing to do.

The reader takes the rows page by page, through the query `ehos_export` (`EhosContract.EiExport`).
The query calls a marked read model a view, and names it by its table.

## How does a team add or take away a mark?

To let a read model leave:

1. Write `ei:` on the read model. The compiler then checks each of its fields
   ([What does the compiler refuse?](#what-does-the-compiler-refuse)).
2. If the engine's storage is below version 9, add a migration that calls
   `EhosContract.Migrations.up(version: 9)`. Below that version, the engine does not start when a
   contract marks a read model.
3. Run `mix ehos_contract.gen.migration --all`. If the table exists, the task writes a migration that
   adds [the record of changes](#the-record-of-changes) to it.
4. Run the migrations, and deploy. The reader takes the view whole the first time.

To stop it, take the mark away, with its `title:` and `date:`, and deploy. The view stops leaving
with that deployment. What EI took before stays in EI.

The record of changes stays on the table until a migration takes it away. While it stays, each write
runs its triggers. The database also keeps the key of each row that leaves the table, because no read
deletes the old keys any more. A key can be the id of a person, also after an erasure. To take the
record away, with that deployment or later, and before you drop the table:

<!-- not compiled: a migration of the host -->
```elixir
def change, do: EhosContract.Migrations.unrecord_changes(:loans, key: [:loan_id])
```

## How does a field decide what leaves?

Three checks decide what of a field leaves, in order. The first check that answers yes decides.

![Checks keep blocked and unmarked personal fields, send ids that could be a person's as pseudonyms, refuse unmarked free text, and send the rest.](img/export-fields.svg)

1. Each field of a marked read model takes the checks in order. Each member of a value that
   the field holds takes them too.
2. Nothing of the field leaves when one of these is true:
   - the field has `ei: :blocked`;
   - its value has `ei: :blocked`, at any depth;
   - it is a member of a value, and the member has `personal:`. No mark of the field lets it leave;
   - the field has `personal:`, and neither `ei: :allowed` nor `ei: :ehos_person`.
3. Any other field goes to the next check.
4. An id that could be the id of a person leaves as a pseudonym. The next section says which ids.
   `ei: :allowed` lets an id that refers to nothing leave as it is, but not the id of a subject.
5. Any other field goes to the last check.
6. Free text fails the compile: a `:string` that is not a code of the domain, in a field without
   `ei: :allowed`. [What does the compiler refuse?](#what-does-the-compiler-refuse) gives the other
   refusals.
7. Any other field leaves as the read model holds it. Examples: an enum, a code of the domain, a
   number, the id of a unit, and a personal field or free text with `ei: :allowed`.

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

An id of a unit, such as `{:id, :rental}`, leaves as it is. The export document lists each one in
`unit_ids`. When a person approves the export, EHOS shows each part of a row that starts to leave.
The ids of units are among those parts, with no list of their own.

<a id="what-does-the-compiler-refuse"></a>

## What does the compiler refuse?

In a marked read model, the compiler refuses ([`P8`](refusals.md#refusals-p)):

- a field that holds free text, a `:string` that is not a code of the domain, without `ei:`. Text
  that a person typed can hold anything. Say what it is: `ei: :blocked`, `personal:`,
  `ei: :allowed` or `ei: :ehos_person`;
- a field of the key that does not leave. The reader could not tell the rows apart;
- a field with `ei: :ehos_person` that holds anything but an `:id` or a `:string`;
- a number whose unit is not in snake_case, such as `unit: :PLN`. The export document gives a unit
  as a snake_case name. Write `unit: :pln`.

The compiler asks none of this of a read model without a mark.

The compiler `:ehos_contract` makes these checks. It also refuses:

- a marked read model without a `table:` ([`P9`](refusals.md#refusals-p));
- 2 read models with one table;
- a title or a date that a document cannot use;
- `subject:` on a field whose value is made of fields ([`X3`](refusals.md#refusals-x)). It marks none
  of those fields. Put it on the field that identifies the subject.

An application can compile without that compiler. The export then applies these rules to the fields
that leave, when it serves a page. A read model that they refuse does not leave, and the export
document gives the reason, `"refused"` or `"no_table"`. A title that they refuse is not shown, and a date that
they refuse is not used. The other checks of a document apply only when the compiler runs.

## How is a read model read as documents?

A read model with `ei: :document` or `ei: :transcript` is also read as documents. A document is a
row with its title, the label of the read model, and each field that leaves with its label. EHOS
shows a document to a person, so the compiler asks more of it ([`P9`](refusals.md#refusals-p)):

- `title:` names a field that leaves as it is: one value, plain, of no one's personal data;
- `date:` names a field that leaves as it is: one `:date` or `:timestamp`. It can be personal, when
  the field has `ei: :allowed`: a reference shows the title of a document, not its date;
- each field that leaves has a `label:` of its own;
- no other read model of the domain that is read as documents has a key that refers to the same
  thing.

A reference to the key of another document is shown as that document's title, unless it leaves as
a pseudonym. An enum is shown as the label of its member.

`title:` and `date:` are optional. `date:` says when what a document tells of happened. Example: a
document of a rental has the day of the rental as its date.

Write `ei: :transcript` when a document is what people said, written down. Examples: the transcript
of a call, a meeting or an interview. Write `ei: :document` for every other document: a note that
somebody wrote about a call, an e-mail, a form. People revise, agree in passing and drop ideas when
they speak, so EI reads speech with other guidance than a written text. The two marks let out the
same rows, documents and pseudonyms, and the compiler asks the same of both.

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
  view whole. A date later than any date given out also starts the record again. A read by changes
  inside a caller's transaction, or of a table that keeps no record, gets it too.
- `400 invalid_since`: a `since` that is not an RFC 3339 instant, a `since` beside a `cursor`, or a
  `since` with `kind=documents`.

What the application erases stops leaving: a page shows a row as its read model holds it after
`forget/2`. What EI took before stays in EI, which erases nothing.

<a id="the-record-of-changes"></a>

## What does the table of a read model that leaves keep?

The reader can take only the rows that changed since its last read. For that, the table of each
marked read model keeps a record of changes:

- the column `ehos_changed_at`, the time of the last insert or update of the row;
- the key of each row that left the table, with the time it left, in `ehos_contract_removed_keys`.

The database writes both, with triggers. The read model's projection writes no date, and a change
that a person makes in SQL is dated too. `TRUNCATE` starts the record again, so the reader then
reads the table whole.

`mix ehos_contract.gen.migration` adds the record to the migration of a new table. For a table that
exists, `mix ehos_contract.gen.migration --all` writes a migration that calls
`EhosContract.Migrations.record_changes/2`. Both need the engine's storage at version 9.
`EhosContract.Testing.assert_read_model_tables/1` fails for a read model that leaves and has no
record. When the key of a view changes, add a migration that calls `record_changes/2` again with
the new key. The record then begins again, and the reader reads the view whole. Add it after the
columns of the new key, and before a change to a column of the old key. Record the new key in
`up/0` and the old key in `down/0`: a rollback of `change/0` removes the record.

<!-- not compiled: a migration of the host -->
```elixir
def change, do: EhosContract.Migrations.record_changes(:loans, key: [:loan_id])
```

## How does the reader read only what changed?

The reader reads a view whole the first time. After that, it reads only the rows that changed since
its last read, and the keys of the rows that left the view.

![The first read takes the view whole and gets a date; a later read sends the date back and gets only the changes.](img/export-reads.svg)

1. The reader asks for the first page of the view, with no `since`.
2. The first page reads the clock, then checks that no other transaction is writing to the table.
   While one is, it reads both again, for up to 2 seconds. It does not hold up a writer of rows.
   The time it read last is `read_at`. Each page of one read gives the same `read_at`.
3. The first page records that it gave out `read_at`. It also deletes up to 10,000 keys of the
   rows that left the table more than 14 days ago. A writer that removes one of those keys again
   waits until the page has recorded.
4. Each page holds rows in key order. For the next page, the reader sends only the `cursor`. The
   cursor carries the date.
5. A projection, or a person in SQL, writes a row. The database dates the row with the time of the
   write, not with the time when its transaction began.
6. When a row leaves the table, the database keeps its key and the time it left.
7. On the next read, the reader sends the `read_at` of its last finished read back as `since`, on
   the first page only:

   ```text
   GET <mount>/queries/ehos_export?view=loans&since=2026-12-22T09:10:00.123456Z
   ```

8. The first page checks that the record of changes goes back to `since`. If it does not, the page
   answers `409 unknown_since`, and the reader reads the view whole. The first page also does
   steps 2 and 3.
9. The page reads each row whose last change is at or after `since`, and the key of each row that
   left the view since then.
10. The page gives the rows, and the keys in `removed`, in one key order. `limit` counts both.

The result: the reader writes each row by its key, and deletes the row of each removed key. Its
copy then equals the view.

Every change that committed before the first page of a read is in that read or in an earlier one.
A change that commits while the read runs is in that read or in the next one.

`read_at` is `null` when the application has no date to give, and only in a whole read:

- the table keeps no record of changes;
- the read runs inside a caller's transaction;
- another transaction was writing to the table for all of the 2 seconds.

A read by changes gets `503 not_ready` with the state `busy` in the last case. The reader asks
again later, and loses nothing: its date stays where it was.

The application keeps the key of a removed row for at least 14 days. The first page of each read
that gives a `read_at` deletes up to 10,000 of the older keys. A view that nobody reads keeps all
its keys. If more than 10,000 rows of a view leave between two reads, the view keeps more keys
after each read.

A `reset/0` that deletes the rows keeps the key of each of them, and a rebuild runs a trigger for
each row. For a large table, empty it with `TRUNCATE` in `reset/0`: the record begins again, and
the reader reads the view whole once. `TRUNCATE` locks the whole table. It waits for each open read
of the table, a page of the reader too, and each new read waits for it.

A writer that turns the triggers off, such as `pg_restore --disable-triggers`, writes no dates.
The dates come from the clock of the database server. If that clock steps back, a write can get
a date before a `read_at` already given. Read the view whole from time to time to take what such a
writer or such a write changed. After a restore of the database, read each view whole. A read by
changes cannot see a row that the restore took back to an earlier state.

## What does the export document say?

`mix ehos_contract.ei_export` writes the document `ehos.ei_export/v1`. For each read model that a
contract of the domain marks, it says whether the read model leaves and why not. A read model
without a mark is not in the document. It gives the schema of each field that leaves, and the
pseudonym of each id. EHOS reads it when a person approves the export.

In this document, a field without a `label:` has the label of its value: the first value in its
chain that has one. Example: a field of `value :fee, :money` has the label of `:money` when `:fee`
has none. A list has the label of the value that it holds. When no value has a label, the label is
`null`.

The schema marks free text with `x-ehos-contract-text: true`, on each part of a field that holds it.
Free text is a `:string` that is not a code of the domain and does not leave as a pseudonym. It
leaves only with `ei: :allowed`, and a name in it leaves as it is. So the person who approves the
export sees which parts hold such text.

```bash
mix ehos_contract.ei_export --domain export_page
```

The export document also says three facts that no page of the application says:

- **The unit of a number.** A field of a value with `unit: :cents` has
  `"x-ehos-contract-unit": "cents"` in its schema. The application sends the number as the read model
  holds it. Nobody converts it.
- **The date of a document.** The entry of the read model has `"date"`, the name of its `date:`
  field, or `null`. The date of each document is the value of that field in the document.
- **What a document is.** The entry of the read model has `"medium"`: `"transcript"` for a read model
  with `ei: :transcript` that leaves, and `null` for every other. A change between `ei: :document`
  and `ei: :transcript` changes no page and no `format`, so it starts no new read. The change
  alone does not make EI read again what it took before.

For the rentals of the example below, the export document has these lines, among others:

```json
{
  "read_model": "rentals",
  "document": true,
  "date": "rented_on",
  "medium": null,
  "fields": [
    {
      "name": "deposit",
      "label": "Deposit",
      "schema": {"type": "integer", "x-ehos-contract-type": "integer", "x-ehos-contract-unit": "cents"}
    }
  ]
}
```

In a deployment, the document goes to EHOS in the bundle, with the manifest of the application:

1. `mix ehos_contract.bundle`, a task of `ehos_contract_auth`, writes the document as
   `ei_export.json`, on one line. It writes the file only when at least one read model leaves.
2. `ehosctl` X.Y.Z or later sends the bundle to EHOS. An earlier `ehosctl` refuses a bundle that
   holds the document.
3. EHOS keeps the document with the deployment. A deployment without the document lets no read
   model out.

Update `ehosctl` before you mark the first read model. The page of `ehos_contract_auth` on the
manifest and the bundle tells the order.

## An example

A tool rental keeps its rentals by depot, with the customer who referred the renter. The
customer's name is personal. The note is free text that the shop keeps. The deposit is in cents. A
rental is read as a document, with the day of the rental as its date. A depot is read as a document
too, with its name as the title. The list of overdue tools has no mark, so it stays in the shop:

```elixir
defmodule Concepts.Export.Domain do
  use EhosContract.Domain, name: :export_page, language: :en

  subdomain :core, "Core", type: :core
  context :rentals, "Rentals", subdomain: :core
  actor :clerk, :human, "Clerk"
  subject :customer, "Customer"

  value :shop_note, :string, ei: :blocked
  value :money, :integer, unit: :cents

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
      field :deposit, :money
      field :rented_on, :date
      field :note, :shop_note
    end

    event :tool_rented, "Tool rented" do
      field :depot_id, {:id, :depot}
      field :depot_name, :string
      field :customer_id, :id, subject: :customer
      field :customer_name, :string, personal: :customer_id
      field :referred_by, {:id, :customer}, optional: true
      field :tool, {:enum, [:drill, :saw, :ladder]}
      field :deposit, :money
      field :rented_on, :date
      field :note, :shop_note
    end
  end

  read_model :rentals, "Rentals",
    projects: :tool_rented,
    table: "export_page_rentals",
    key: :rental_id,
    ei: :document,
    date: :rented_on do
    field :rental_id, {:id, :rental}, label: "Rental"
    field :depot_id, {:id, :depot}, label: "Depot"
    field :customer_id, :id, subject: :customer, label: "Customer"
    field :customer_name, :string, personal: :customer_id
    field :referred_by, {:id, :customer}, optional: true, label: "Referred by"
    field :tool, {:enum, [:drill, :saw, :ladder]}, label: "Tool"
    field :deposit, :money, label: "Deposit"
    field :rented_on, :date, label: "Rented on"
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

  read_model :overdue, "Overdue tools",
    projects: :tool_rented,
    table: "export_page_overdue",
    key: :rental_id do
    field :rental_id, {:id, :rental}
    field :reason, :string, optional: true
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
| `deposit` | as it is: a number, with its unit in the export document |
| `rented_on` | as it is: the date of the document |
| `note` | no: its value is `ei: :blocked` |

Nothing of `overdue` leaves: it has no mark. So the compiler asks nothing about the free text in
`reason`, and its table keeps no record of changes.

A document of `depots` has the depot's name as its title. A document of `rentals` refers to a depot,
so it shows the depot's name.

## Next steps

- [Write a read model and its query](read-models.md): the table and the module of a read model.
- [How does the engine keep and erase personal data?](personal-data.md): subjects and erasure.
- [What are actors, values, entities and external systems?](domain-data.md): values and entities.
