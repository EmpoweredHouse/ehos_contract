# Read people, and ask what they may do

This page tells a developer how the application reads people from EHOS. A form can then offer a
list of employees, instead of a text field for a name. The application can also ask EHOS who may do
a task, and offer only those people. The application asks as itself, not as a signed-in person.

## Prerequisites

- You did the steps of [Get started](getting-started.md).
- Someone who manages people in EHOS agrees to what the application asks, for each environment.
  Until then, EHOS refuses each call.
- For `ehos.yaml/v9`, your installation runs EHOS 0.51.0 or later. EHOS 0.50.0 does not say
  whose people it lists, so each call that names a list gives `:unsupported`. EHOS 0.49.0 deploys
  the application but refuses each reading of the people. An earlier EHOS refuses the manifest when
  it deploys. Until your installation has EHOS 0.51.0, stay at `people: read`.

## 1. Ask for the people in `ehos.yaml`

Add `needs.people` to the `ehos.yaml` of the application, at `ehos.yaml/v9`:

```yaml
schema: ehos.yaml/v9
needs:
  people:
    list: application      # or company
    capabilities: check    # leave this line out if the application does not ask it
```

| Key | Value | What the application asks for |
| --- | --- | --- |
| `list` | `application` | the people with a role in this application, in the environment where it runs |
| `list` | `company` | everyone in the company |
| `capabilities` | `check` | which of its own capabilities people hold |

`list` is required. Ask for `application`, unless a page must offer a person who has no role in the
application. The person who agrees can agree to less than the application asks for.

From `ehos.yaml/v3` to `ehos.yaml/v8`, the one form is `people: read`. It asks for everyone in the
company, and not for the capabilities.

**Result:** EHOS gives the workload `EHOS_CLIENT_ID` and `EHOS_CLIENT_KEY_FILE`, also when the
application does not sign people in. The request grants nothing. EHOS answers only after someone who
manages people agrees.

## 2. Configure the credential of the application

Where EHOS gives the two variables, map them to `workload:`, and add `EhosContract.Auth.Workload`
to the supervision tree:

```elixir
# config/runtime.exs, beside issuer:
if client_id = System.get_env("EHOS_CLIENT_ID") do
  config :ehos_contract_auth,
    workload: [
      client_id: client_id,
      client_key_file: System.fetch_env!("EHOS_CLIENT_KEY_FILE")
    ]
end

# the supervision tree
workload =
  if Application.get_env(:ehos_contract_auth, :workload),
    do: [EhosContract.Auth.Workload],
    else: []

children = [MyApp.Repo, EhosContract, EhosContract.Auth] ++ workload
```

Without `workload:`, the child refuses to start. In development, in tests, and in a release without
EHOS, nothing is configured. The pages then get the answers of [Use people, grants and mail where
EHOS does not answer](without-ehos.md).

If EHOS uses a certificate authority of its own, give its file to this child too:
`{EhosContract.Auth.Workload, cacertfile: ca}`.

`EhosContract.Auth.Workload` holds the credential of the application. The people and
[mail](mail.md) use the same credential.

The child refuses to start, and the boot of the host stops, in each of these cases:

- `workload:` is missing, empty, or has a key other than `client_id` and `client_key_file`.
- The issuer is not `https://<host>[:port]` alone.
- `client_id` is not a string with text.
- The key file is not the one private Ed25519 JWK that EHOS gives.

`config :ehos_contract_auth, :people` and the child `EhosContract.Auth.People` are the older names
of this configuration and this child. If you keep `people:`, check that key in the condition. They
still start the process, with the name `EhosContract.Auth.Workload`, and log a warning. If you
configure `:workload` and `:people`, the child refuses to start.

**Result:** the child runs. It fetches nothing at start, so the host starts also while EHOS is down.

## 3. Read the people

On a page, ask `EhosContract.Auth.People.directory/0` for the people:

```elixir
directory = EhosContract.Auth.People.directory()

{:ok, %{people: people, next: next}} = directory.list(in: :application, q: "ad", limit: 50)
# next is nil on the last page
if next do
  {:ok, %{people: more, next: _}} = directory.list(in: :application, after: next)
end

{:ok, person} = directory.get(id)
# %EhosContract.Auth.People.Person{id: "6f1c…", email: "ada@example.com", name: "Ada Lovelace", state: :joined}
```

`directory/0` gives `EhosContract.Auth.People` where `workload:` is configured. Elsewhere, it gives
a module that does not call EHOS: [Use people, grants and mail where EHOS does
not answer](without-ehos.md).

`list/1` takes these options:

| Option | Value |
| --- | --- |
| `in:` | `:application`, the people with a role in this application, or `:company`, everyone in the company |
| `capabilities:` | from 1 to 20 names of capabilities, only with `in: :application` and without `state:`: the people who hold each of them |
| `q:` | the start of the name or the email, 2048 bytes or fewer |
| `state:` | `:invited`, `:joined`, or a list of both; both when not given |
| `limit:` | from 1 to 500 people on a page |
| `after:` | the `next` of the page before, without `q:`, `state:` and `limit:`: it holds those of the first page; `nil` raises |
| `deadline:` | the milliseconds that the whole call may take: [Give a call a deadline](#5-give-a-call-a-deadline) |

With `ehos.yaml/v9`, give `in:` in each first call. Without it, EHOS refuses the list, and the call
answers `:unavailable`. With `people: read`, a call without `in:` gives everyone in the company.

EHOS gives the people in the order of their emails, and never gives a disabled person in a list.
`get/1` also gives a disabled person, with `state: :disabled`.

An option that EHOS would refuse raises `ArgumentError` before the package asks EHOS.

**If `next` goes through the browser, give `in:` and `capabilities:` again beside `after:`.** The
package does not sign `next`, and a person can change it. If `next` is for another list than the
call names, the call raises. A call with `after:` alone gives the list that
`next` names. The package does not see a change of `q:`, `state:` or `limit:` in `next`. If the page
must hold these, keep `next` on the server.

To read every person at one time, use `EhosContract.Auth.People.all/1`. It reads pages of 500, and
answers `{:error, :too_many}` if there are more people than its `max:`, 10,000 by default. It
never gives a part of the list. It can make 21 calls one after another, so do not use it in a
request that a person waits for.

**Result:** `people` is a list of `EhosContract.Auth.People.Person`, each with `id`, `email`, `name`
and `state`.

Keep the `id` of a person, never the email. The `id` never changes, and it is the `sub` that the
sign-in gives for the same person. An email can change, and EHOS can later give it to another
person. On the page, show the email beside the name, because 2 people can have the same name.

## 4. Ask who may do a task

To offer only the people who can approve an order, name the capability in the list. The name is the
name of the application, a dot, and the name of the command, the query or the recording:

```elixir
{:ok, %{people: approvers}} =
  directory.list(in: :application, capabilities: ["shop.approve_order"])
```

Before the application gives the task to the person whom the form names, ask again. The form can be
old, or the browser can send another id:

```elixir
case directory.check(people: [id], capabilities: ["shop.approve_order"], deadline: 2_000) do
  {:ok, %{^id => true}} -> assign(order, id)
  {:ok, %{^id => false}} -> {:error, :may_not_approve}
  {:error, _reason} -> {:error, :could_not_tell}
end
```

`check/1` takes from 1 to 100 ids and from 1 to 20 capabilities. For each id, it answers `true` if
the person holds all the capabilities, through any of their roles in the application, in this
environment.

**`false` and an error are different answers.** `false` is the answer of EHOS: the person has not
joined, is disabled, or has no role that gives one of the capabilities. An error says that nobody
could tell. If EHOS cannot answer for 1 id, the call gives an error for all of them.

EHOS does not say 2 things, so the application must check them:

- **`true` is not about one record.** A role can give a capability for some records only, for
  example for the orders of one branch. The application decides when the person acts, with the
  credential of that person.
- **EHOS does not know who asks.** The application checks that the signed-in person may give the
  task.

**Result:** the form offers only people who may approve, and the application refuses an id of
another person.

This repository has [an example with its
tests](https://github.com/EmpoweredHouse/ehos_contract/blob/main/sandbox/lib/fulfilment/tasks/assignees.ex):
the lead of an order desk gives a person a task. The example asks from a supplier of the engine, so
each call through `EhosContract.call/3` or over HTTP gets the check, not only the form. It also
shows what to do with a capability that a role gives for some records only. The example refuses an id
that names nobody (`:unknown_person`), because it asks about 1 person and a second try gets the same
answer. Each other error stays an error.

If you keep the id and later compare it with the `sub` of a credential, keep it in lower case.
`check/1` takes an id in upper case, but `sub` is in lower case.

## 5. Give a call a deadline

Without `deadline:`, a call can take 40 seconds or more when EHOS does not answer. In a database
transaction, the call holds a connection of the pool for that time. So give `deadline:` when you
call from a transaction, or from a supplier of the engine, which runs in one:

```elixir
directory.get(id, deadline: 2_000)
```

The deadline covers the whole call: the wait for the credential, each request and each new try.
`EhosContract.Auth.People.all/1` takes it for all its pages together.

**Result:** when the time ends, the call answers `{:error, :unavailable}`.

## How does the application get its credential?

The workload process gets the credential at the token endpoint of EHOS, with the client credentials
grant, and signs the request with the client key. EHOS issues the credential for 10 minutes.

- It keeps the credential until 60 seconds before it expires, and gets a new one in the background.
  If that fails, it keeps the credential that is still valid.
- Callers that need a credential at the same time wait for one request. A caller waits 12 seconds or
  less.
- After EHOS refuses or does not answer, the process gives the same answer for 5 seconds. It does
  not ask EHOS again in that time.
- If EHOS refuses the credential with 401, the call gets a new credential and tries one more time.

Each request to EHOS uses https, follows no redirect, reads 1 MiB or less, and stops after 10
seconds. When EHOS does not answer, a call answers in about 40 seconds or less. When EHOS refuses, a
call answers at once.

## What occurs with an older EHOS?

EHOS 0.49.0 and earlier do not know the 2 lists. They ignore `in=application`, and can answer
with everyone in the company. EHOS 0.50.0 knows the lists, but does not say which one it gives.
The package accepts neither answer as the list of the application:

- EHOS 0.51.0 or later says in each answer whose people the list holds, and for which capabilities.
- The package compares that with the call. If the answer does not say it, the call gives
  `:unsupported` and no person.

The package reads the answer, not the version number of EHOS. During an upgrade, an old EHOS and a
new one can answer in turn, so only the answer itself says which EHOS wrote it.

`check/1` gives `:unsupported` when EHOS does not serve the check.

The package keeps no copy of the people. When EHOS cannot answer, the call fails and the page tells
the person. The rest of the application continues to work.

## What can go wrong

A call that fails tells why, so that the page can tell the person in words. No error means "no": only
the `false` of `check/1` does. A call never raises for what EHOS does, also when the workload process
does not run.

| Error | When |
| --- | --- |
| `:not_agreed` | Nobody who manages people agreed for this environment, the agreement was withdrawn or does not cover this list or the check, or the deployment does not ask for it now |
| `:not_found` | `get/1` of an id that names nobody. An id that is not a UUID gets this answer without a request to EHOS. |
| `:not_asked` | The deployment asks for neither the people nor mail. A deployment that asks only for mail gets `:not_agreed`. |
| `:unknown_person` | `check/1` of an id that names nobody. An id that is not a UUID gets this answer without a request to EHOS. |
| `:unknown_capability` | The version of the application that runs in the environment does not declare one of the capabilities. The log gives the sentence of EHOS, which names it. |
| `:unsupported` | This EHOS is older than the 2 lists and the check. Upgrade EHOS. |
| `:rate_limited` | The limits of EHOS: 60 credentials a minute, 600 calls a minute |
| `:unavailable` | EHOS cannot be reached, fails, refuses the client in another way, or gives an answer that it never gives. Also when the workload process does not run, or gives no credential in 12 seconds, or when the `deadline:` ends. |

## Next steps

- [Send mail](mail.md): send mail to these people with the same credential.
- [Let a person grant a role](grants.md): invite a person with a role from a page.
- [Use people, grants and mail where EHOS does not answer](without-ehos.md): the stand-ins for
  development and tests.
