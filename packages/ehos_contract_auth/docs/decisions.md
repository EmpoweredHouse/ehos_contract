# How is each decision recorded?

This page tells how `EhosContract.Auth` decides about the actor of a credential, and which row it
writes for each decision. It also tells what the row costs, and how long the application keeps it. It is for a developer
who configures the package, and for a person who must answer who tried to do what. The *Authorizer*
is the module that the engine asks if the actor of a credential can make a call. The
[glossary of the engine](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/glossary.md)
defines it, and the words *capability* and *scope*.

## What does the package decide?

`EhosContract.Auth` is an Authorizer, after you configure
`config :ehos_contract, authorizer: EhosContract.Auth`. The engine asks it about each command, query
and recorded event that comes with a credential.

The package has no rule of its own. It decides with `EhosContract.Authorizer.check/2` alone:

- the credential must grant the capability, in `cap`;
- for a scoped call, the value that the call asks for must be among the values in `scp`.

So the package narrows nothing that the credential grants. [How is a call
authorized?](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/authorization.md)
tells how the engine asks, and each refusal of `check/2`.

## What does a row hold?

The package writes 1 row to `ehos_contract_auth_decisions` for each decision. It records a
refusal as carefully as an acceptance. A refusal writes nothing to the tables of the engine, so
this row is the only record of it.

| Column | Value |
| --- | --- |
| `id` | the primary key |
| `decided_at` | the time of the database when it wrote the row |
| `subject` | the `sub` of the credential |
| `client_id` | the `client_id` of the credential, or `NULL` if it names no client |
| `act` | the party that acts for the subject, from the `act` of the credential, or `NULL` |
| `kind` | `command`, `query` or `record` |
| `capability` | the capability that the call needs |
| `contract`, `contract_version` | the `id:` of the contract, and its version |
| `scope_dimension` | for a scoped call, the field of the scope, `view` for a page of the export to EHOS's reader, otherwise `NULL` |
| `scope_value` | for a scoped call, the value that the call asks for, the table of the read model for a page of the export, otherwise `NULL` |
| `outcome` | `allowed` or `refused` |
| `reason` | for a refusal, its reason, such as `missing_capability`, otherwise `NULL` |

A scope value is text that the caller sends, so the row does not always keep it as sent:

- **The engine passes no value that does not fit the type of the scope field.** Then the row has
  `NULL` in `scope_value`. The call gets a refusal.
- **The engine cannot decode some requests.** For these, it passes the value as sent. But it
  passes no value with a NUL, no value that is not valid UTF-8, and no value over 255 bytes.
- **The package records some values as a digest**: `sha256:` and the hex digest of the value.
  It does this for a value with a NUL, a value that is not valid UTF-8, and a value over 256
  bytes. It also does this for a value that starts with `sha256:`. So each `sha256:` value in the
  table is a digest that the package wrote.

So a value that an attacker made gets the decision of `check/2`, as each other value does, and
does not make the request fail. Only the record changes, not the decision.

## What does the row not record?

- **The row records the authorization, not the command.** An allowed command can still be rejected
  on an invariant, or fail in the code. The row of the engine in `ehos_contract_commands` records
  what became of the command. An accepted command thus has two rows, one in each table.
- **A credential that does not verify gets no row.** It names nobody. `EhosContract.Auth.Plug` logs
  it instead: [The credential](credential.md#what-does-the-plug-answer-over-http).
- **A declaration that no person can use gets no row.** It has no capability. The engine refuses
  the call with `:missing_capability`, and does not ask the Authorizer.
- **A refusal of an Authorizer of your own gets no row.** Your module refuses first, and does not
  call `EhosContract.Auth.authorize/2`. So the package does not see the call. The package has no public
  function that writes the row of another refusal.

## When is the row written?

The engine asks the Authorizer before its own transaction starts. A refused call starts no
transaction, and the package must record the refusal too. The row goes through the connection that
the call is on:

- **If the call is not in a transaction**, the row is one `INSERT` that commits on its own.
  `EhosContract.Plug` calls this way.
- **If the caller wraps `EhosContract.dispatch/3` in its own transaction and rolls it back**, the
  row goes too. A refusal then leaves no record at all.
- **If the package cannot write the row, the call raises.** `EhosContract.Plug` does not catch the
  exception, so the server of the host answers 500. The package makes no decision that it did not
  record.

> **Do not call `dispatch/3` in a transaction that a refusal rolls back.**
> If your code rolls back for each `{:error, _}`, each refusal loses its only record. Call
> `dispatch/3` outside that transaction.

## What does it cost?

Each call that gets to the package writes 1 row: 1 `INSERT`. A page of documents for EHOS's reader
writes 1 more row for each view that it takes titles from. For a query, these rows are the only writes
that the package and the engine make. The code of the query can write more. Plan for 1 more write
for each call.

The table has the index of its primary key, and 2 other indexes: on `decided_at`, and on `subject`
and `decided_at`.

## How long are the rows kept?

The application decides. The package deletes no row. A common choice is to keep the rows as long as
the application keeps its own log.

The index on `decided_at` finds the old rows. Delete them in batches, from a job, for example:

```elixir
defmodule MyApp.PruneDecisions do
  @batch """
  DELETE FROM ehos_contract_auth_decisions
  WHERE id IN (
    SELECT id FROM ehos_contract_auth_decisions
    WHERE decided_at < now() - interval '400 days'
    ORDER BY decided_at
    LIMIT 10000
    FOR UPDATE SKIP LOCKED
  )
  """

  def run do
    case MyApp.Repo.query!(@batch) do
      %{num_rows: 0} -> :ok
      _more -> run()
    end
  end
end
```

Call `run/0` outside a transaction, so that each batch is one short transaction. One `DELETE` of all old rows can take longer than the timeout
of the repo, and then it deletes nothing.

## Next steps

- [The credential](credential.md): what the package verifies before it decides.
- [What does each answer write?](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/authorization.md#what-does-each-answer-write):
  each answer of a call, and the rows that it writes in each table.
- [Write an Authorizer](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/authorizer.md):
  add a rule of your own, and keep the rows of this package.

<!-- Decisions behind this page:
EHOS's decisions this package follows: every decision recorded, a refusal as carefully as an
acceptance, in the application's own table.
#66: a scope value a text column cannot hold, or past 256 bytes, recorded as its digest.
-->
