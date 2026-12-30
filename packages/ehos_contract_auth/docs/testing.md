# Test the application without EHOS

This page tells a developer how to test an application that uses `ehos_contract_auth`, with no
running EHOS. A test makes its own credentials, checks that each entry point refuses a
credential without the capability, and signs a browser in.

## Prerequisites

- You did the steps of [Get started](getting-started.md). In the test environment, `issuer` and
  `audience` are set, and `EhosContract.Auth` is in the supervision tree after the repo.
- In `config/test.exs`, `issuer` is an address that does not answer, such as
  `https://ehos.test`. The tests need only the test key of step 2. The key process fetches the
  keys after it starts, and that fetch fails without a real EHOS. The first credential waits until
  that fetch ends, and a fetch can take 5 seconds. Use an address that no DNS resolves, so that
  the fetch ends at once.
- For tests with no network at all, give the child a plug in place of EHOS:
  `{EhosContract.Auth, plug: {Req.Test, MyApp.Keys}}`. The child takes `plug:` only
  with `pin_keys: true` where the package trusts the line, step 1.
- `config :ehos_contract, authorizer: EhosContract.Auth` is set, so the engine asks the package
  about each call.
- A test that makes a credential or signs a browser in owns a connection of the Ecto sandbox. These
  functions read and write through the repo of the engine.

## 1. Let the tests trust a test key

> **Put `pin_keys: true` only in `config/test.exs`.** The package trusts the line only where the
> environment of Mix is `:test`, as in `mix test`. If another environment sets the line, the
> children of the package do not start. The package also refuses the line in a release
> (`RELEASE_NAME` or `RELEASE_ROOT` is set) and in a container that EHOS started (`EHOS_ISSUER` or
> `EHOS_AUDIENCE` is set), whatever the environment of Mix is. With the line, code in the tests can
> make the application trust keys and answers that EHOS did not give:
>
> - `EhosContract.Auth.Keys.pin/2` adds a key;
> - the `plug:` option of the `EhosContract.Auth` child answers in place of the keys of EHOS;
> - the `plug:` option of the `EhosContract.Auth.SignIn` child answers in place of the sign-in of EHOS;
> - the `plug:` option of the `EhosContract.Auth.Workload` child answers in place of the API of EHOS;
> - `sign_in/3` starts a sign-in stand-in that never calls EHOS;
> - the `Testing` stand-ins answer for EHOS: [Use people, grants and mail where EHOS does not
>   answer](without-ehos.md).

```elixir
# config/test.exs
config :ehos_contract_auth, pin_keys: true
```

**Result:** the test helpers work. Without the line, `credential/3`, `sign_in/3` and the `Testing`
stand-ins raise `ArgumentError`, and the message tells you to add the line.

## 2. Make a credential

Add `use EhosContract.Auth.Testing` to the test module. Then make a credential for a subject, with
its capabilities:

```elixir
use EhosContract.Auth.Testing

token = credential("u-anna", ["clinic.record_payment"])
```

For a scoped capability, give its values as the third argument, as the `scp` claim carries them:
`%{"clinic.open_visits" => %{"clinic_id" => ["7"]}}`. EHOS does not issue scope values yet. So
outside a test, each call to a scoped capability through EHOS gets `{:error, :unscoped_grant}`:
[The application manifest](manifest.md#offers).

**Result:** `token` is a credential that `verify/2` accepts:

- The package signs it with an Ed25519 key that it makes one time for each test run.
- The package pins the key in the running key process. The key stays through each refresh, and the
  package never writes it to the key table.
- The claims are those of EHOS: the configured `iss` and `aud`, and 10 minutes of life from
  `EhosContract.Clock.now/0`.

Send the token to the entry point as a client does, such as in an `authorization: Bearer` header.

To test what the application records about the client, give `client_id:` and `act:` in the fourth
argument. Without them, the credential names no client.

```elixir
token = credential("u-anna", ["clinic.record_payment"], %{},
  client_id: "assistant",
  act: %{"sub" => "assistant-3"}
)
```

## 3. Check that each entry point refuses a credential without the capability

The engine does not know the entry points of the host: an HTTP route, a LiveView event, a job that
gets a credential. So give the check a function for each capability that your contracts declare.
The function calls your entry point with the token:

```elixir
test "every entry point refuses a credential without the capability" do
  assert_every_entry_refuses([Clinic.Contracts.VisitSettlement], %{
    "clinic.record_payment" => fn token ->
      build_conn()
      |> put_req_header("authorization", "Bearer " <> token)
      |> put_req_header("content-type", "application/json")
      |> post("/api/commands/clinic.record_payment", ~s({"visit_id": "visit-anna"}))
    end
    # ... one entry for each capability that the contracts declare
  })
end
```

For each capability, the check calls each of its functions with a credential that grants each
other capability. Then it asserts two things:

- `ehos_contract_auth_decisions` has at least one `refused` row with `missing_capability` for that
  credential and that capability;
- the number of rows in the log of the engine and in `ehos_contract_commands` did not change. The
  check counts the rows: it does not compare their content.

**Result:** the test passes when each entry point refuses. The check also fails in these cases:

- a capability that the contracts declare has no entry;
- an entry names a capability that the contracts do not declare.

So the test fails when a contract in its list gets a capability without an entry.

A capability `<name>.subscribe`, which a contract makes for each event that it takes from another
application, needs no entry. The check fails on an entry for it, because it is the capability of
the application, not of a person.

The check proves that each entry point refuses. It does not prove that each path into the domain
goes through an entry point.

### A page signed in through EHOS

A page behind `EhosContract.Auth.Session` takes no bearer token. It reads the session of the
browser. Give its entry as `{:browser, fn browser_token -> ... end}`. A capability can take a list
of entries, such as its route and its page:

```elixir
# post_command/2 is a helper of your tests, which posts the command as step 3 does
"clinic.record_payment" => [
  fn token -> post_command(token, "clinic.record_payment") end,
  {:browser,
   fn browser_token ->
     {:ok, view, _html} =
       build_conn()
       |> Plug.Test.init_test_session(%{EhosContract.Auth.Session.session_key() => browser_token})
       |> live("/visits/7")

     render_hook(view, "record_payment", %{"amount" => "120.00"})
   end}
]
```

For a browser entry, the check signs a browser in with `sign_in/3`, without the capability. The
function puts the token in the session of the test, opens the page and sends the event. Each entry
of a list gets a subject of its own.

Send the event with `render_hook/3`, or submit the form with values that are valid. A page can hide
its form from a person without the capability. The engine must refuse the event all the same, so
the test sends it.

A page can also ask for the capability when it mounts, for example to hide a button. `live/2`
mounts the page two times, so the check finds more than one `refused` row. That is not an error.

The check cannot tell the rows of the mount from the row of the event. On such a page it passes
even when the test never sends the event, or when the event's handler stops before it asks. So
the test must send the event: the check does not catch a test that forgets to.

If the page reads a scoped query for another capability when it mounts, give the scopes as
`scopes:`. The check gives them to each credential and each browser. Without them, the query is
refused with `unscoped_grant` before the test sends the event.

```elixir
assert_every_entry_refuses(contracts, entries,
  scopes: %{"clinic.open_visits" => %{"clinic_id" => ["7"]}}
)
```

**Result:** the test passes when the page refuses the event. The check counts capabilities, not
pages. A capability whose page has no entry passes on its other entry, so add an entry for each
page that issues the command.

## 4. Sign a browser in

To test a page behind `EhosContract.Auth.Session`, sign a browser in without EHOS:

```elixir
token = sign_in("u-anna", ["clinic.record_payment"])

conn =
  build_conn()
  |> Plug.Test.init_test_session(%{EhosContract.Auth.Session.session_key() => token})
  |> get("/visits/7")
```

**Result:** the session plug lets the request through. `EhosContract.Auth.Session.actor/2` gives the
actor of a credential that `credential/3` made. `sign_in/3` writes the session row that a sign-in
through EHOS writes.

To sign the browser out, call `sign_out/1`:

```elixir
:ok = sign_out(token)
```

**Result:** the session plug treats the browser as signed out. It redirects a page to the sign-in,
and answers 401 to other requests.

If no `EhosContract.Auth.SignIn` child runs, `sign_in/3` starts a stand-in under its name. The
stand-in never calls EHOS, and keeps the name until the test run ends. So `config/test.exs` needs no
`sign_in:`. If a test starts a sign-in child of its own, give the child another `name:`, and pass
that name to `sign_in/3` as `sign_in:`.

## 5. Give the answers of EHOS for people, grants and mail

Configure the three `Testing` stand-ins in `config/test.exs`:

```elixir
config :ehos_contract_auth,
  pin_keys: true,
  people_directory: EhosContract.Auth.Testing.People,
  granter: EhosContract.Auth.Testing.Grants,
  mail_sender: EhosContract.Auth.Testing.Mail
```

Then a test tells whom EHOS knows and what it answers, and sees the mail that the application asks
to send:

```elixir
# EHOS knows Ada; or answers as EHOS that has not agreed
stub_people([%{id: "6f1c0a1e-0000-4000-8000-000000000001", email: "ada@example.com", name: "Ada"}])
stub_people({:error, :not_agreed})

# Ada may approve an order, so check/1 answers true for her; or EHOS cannot tell
stub_people([
  %{
    id: "6f1c0a1e-0000-4000-8000-000000000001",
    email: "ada@example.com",
    capabilities: ["shop.approve_order"]
  }
])
stub_people({:error, :unavailable})

stub_grants({:error, :beyond_rule})
stub_mail({:error, :not_agreed})

# the code under test sends mail, as the application does, such as through
# EhosContract.Auth.Mail.deliver/1; then:
assert_received {:ehos_mail, message}
assert message[:to] == [{:person, "6f1c0a1e-0000-4000-8000-000000000001"}]
```

**Result:** a stub holds for the test and for the processes that it starts, a LiveView or a task
too. It does not hold for another test, so the tests stay `async: true`. [Use people, grants and
mail where EHOS does not answer](without-ehos.md) tells what each stand-in answers without a stub.

If you use Mox or Hammox, you can use mocks in place of the `Testing` stand-ins:

1. `defmock` the three behaviours: `EhosContract.Auth.People.Directory`,
   `EhosContract.Auth.Grants.Granter` and `EhosContract.Auth.Mail.Sender`.
2. `stub_with/2` each mock with `EhosContract.Auth.People.Directory.Static`,
   `EhosContract.Auth.Grants.Local` and `EhosContract.Auth.Mail.Local`.

The callbacks use the types of `People`, `Grants` and `Mail`. So a Hammox mock refuses an answer that
EHOS never gives, such as `{:error, :timeout}`. The tests of the package hold each implementation
that it ships to those types.

## What can go wrong

| What you see | Cause and fix |
| --- | --- |
| `ArgumentError` that tells you to set `pin_keys: true` | `config/test.exs` does not have the line of step 1. Add it. |
| `ArgumentError`: `pin_keys: true is set where no test runs` | The line of step 1 is in a file that another environment or a release reads. Move it to `config/test.exs`. If the message names `RELEASE_NAME`, `RELEASE_ROOT`, `EHOS_ISSUER` or `EHOS_AUDIENCE`, remove that variable from the environment of `mix test`. |
| `ArgumentError`: the key process is not running | `EhosContract.Auth` is not in the supervision tree of the test environment. Add it after the repo. |
| `assert_every_entry_refuses/3` finds no `refused` row | The entry point does not call `EhosContract.dispatch/3`, `EhosContract.call/3` or `EhosContract.query/3`, or the authorizer is not `EhosContract.Auth`. |
| A browser entry fails with `MatchError` on `{:error, {:redirect, ...}}`, or `live/2` raises on a 401 | The page has no session, and `live/2` failed in the entry before the check could look. The token is not in the session under `session_key/0`, or the page reads another sign-in child than `sign_in:` names. |
| `assert_every_entry_refuses/3` finds no row for a browser entry | The event did not reach the engine: send it with `render_hook/3`, and with values that are valid. Or an entry that does not stop at a failed `live/2` met a page with no session (the row above). |
| A stub has no effect | The stub was made in `setup_all`, which runs in another process. Make it in the test or in `setup`. |
| `:ehos_unavailable`, or the session plug answers 503 | The stand-in of the sign-in cannot renew. The test moved `EhosContract.Clock` past the 10 minutes of the credential, or asked `Session.credential/3` for another application. |

## Next steps

- [Use people, grants and mail where EHOS does not answer](without-ehos.md): the stand-ins for
  development and tests.
- [The credential](credential.md): what `verify/2` checks, and each refusal.
- [Sign people in through EHOS](sign-in.md): what a sign-in through EHOS does, which `sign_in/3`
  copies.

<!-- Decisions behind this page:
#560, #591: pin_keys is trusted only where Mix's environment is :test, and stops the boot anywhere
else. #620: and never in a release or a container EHOS started, whatever Mix's environment is.
-->
