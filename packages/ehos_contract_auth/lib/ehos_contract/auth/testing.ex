defmodule EhosContract.Auth.Testing do
  # The check that every entry point refuses, which EHOS asks of an application.
  @moduledoc """
  Credentials for a host's tests, and the check that every entry point refuses one
  without the capability.

      use EhosContract.Auth.Testing

      test "every entry point refuses a credential without the capability" do
        assert_every_entry_refuses([Clinic.Contracts.VisitSettlement], %{
          "clinic.record_payment" => [
            fn token ->
              build_conn()
              |> put_req_header("authorization", "Bearer " <> token)
              |> put_req_header("content-type", "application/json")
              |> post("/api/commands/clinic.record_payment", ~s({"visit_id": "visit-anna"}))
            end,
            {:browser,
             fn browser_token ->
               {:ok, view, _html} =
                 build_conn()
                 |> init_test_session(%{EhosContract.Auth.Session.session_key() => browser_token})
                 |> live("/visits/visit-anna")

               render_hook(view, "record_payment", %{"amount" => "120.00"})
             end}
          ],
          # … one entry, or a list of them, per capability the contracts declare
        })
      end

      test "a receptionist records a payment" do
        token = credential("u-anna", ["clinic.record_payment"])
        # … call the entry point with it, and assert what it did
      end

  **Why a map from every capability to an entry point.** The engine cannot drive a
  host's door, which it does not know: an HTTP route, a LiveView event, a job that
  arrives with a credential. The host names, for each capability its contracts
  declare, a function that calls its own door with a token, or a list of them. The
  check then calls each one with a credential that grants every other capability and
  not this one, and asserts the door refused it where it should: a `refused` row with
  `missing_capability` in `ehos_contract_auth_decisions`, and nothing new in the
  engine's log or in `ehos_contract_commands`. A capability the contracts declare
  and the map does not name fails the check, and so does a key the contracts do not
  declare, so a new command cannot be added unchecked.

  **A page signed in through EHOS** takes no bearer token: it reads the browser's
  session. Its entry is `{:browser, fn browser_token -> … end}`: the check signs a browser
  in without the capability (`sign_in/3`), and the entry puts the token in the test's
  session, opens the page and sends its event, with `render_hook/3` or a valid submit. A
  page may hide its form from a person without the capability; the engine must refuse
  the event anyway, so the entry sends it all the same. The check counts capabilities,
  not pages: a capability whose page the map does not list passes on its other entry.

  `<name>.subscribe`, which a contract derives for each event it consumes from another
  application, is not a person's and has no door: it needs no entry, and takes none.
  The check proves that each door refuses, not that every path into the domain passes
  through one.

  **The test key.** `credential/3` signs with an Ed25519 key made once per test run
  and pinned in the running `EhosContract.Auth.Keys` (`EhosContract.Auth.Keys.pin/2`):
  trusted like EHOS's, kept through refreshes, never written to the table. Pinning
  needs `config :ehos_contract_auth, pin_keys: true` in `config/test.exs` and Mix's
  environment `:test`, as in `mix test`, outside a release and a container EHOS started,
  and raises without them. No running EHOS is needed. The key process still makes its first fetch of the
  keys, and the first credential waits for it; a `plug:` on the `EhosContract.Auth` child
  answers it without the network. The claims are EHOS's — the configured `iss` and `aud`,
  ten minutes of life from `EhosContract.Clock.now/0`.

  **A browser signed in.** `sign_in/3` writes a session for a page behind
  `EhosContract.Auth.Session`, as signing in through EHOS does, and returns the token
  for the test's session; `sign_out/1` ends it. Without an `EhosContract.Auth.SignIn`
  child, a stand-in that never calls EHOS takes its name, so `config :ehos_contract_auth,
  sign_in:` is not needed in `config/test.exs`.

  **People and grants without EHOS.** With

      # config/test.exs
      config :ehos_contract_auth,
        people_directory: EhosContract.Auth.Testing.People,
        granter: EhosContract.Auth.Testing.Grants,
        mail_sender: EhosContract.Auth.Testing.Mail

  `EhosContract.Auth.People.directory/0` lists nobody,
  `EhosContract.Auth.Grants.granter/0` answers every grant as made and
  `EhosContract.Auth.Mail.sender/0` every message as taken, until a test says otherwise
  with `stub_people/1`, `stub_grants/1` or `stub_mail/1`. A message the application asks
  to send comes to the test as `{:ehos_mail, message}`, for `assert_received`.

  What a test says holds for it and for the processes it starts, a LiveView's and a
  task's, which name it among their `$callers`, and for no other test, so the tests stay
  `async: true`. A host that uses
  Mox or Hammox can instead `defmock` the three behaviours and `stub_with/2` them with
  `EhosContract.Auth.People.Directory.Static`, `EhosContract.Auth.Grants.Local` and
  `EhosContract.Auth.Mail.Local`. Like the test key, the three `Testing` stand-ins answer
  only with `pin_keys: true` where Mix's environment is `:test`, outside a release and a
  container EHOS started, and raise without it.

  A stub is made in the test itself, or in a `setup` block, which runs in the test's
  process; one made in `setup_all` runs in another process, which the test does not name
  among its `$callers`, and is not seen.

  `credential/3`, `sign_in/3`, `sign_out/1` and `assert_every_entry_refuses/3` run in the
  test process and read and write through the engine's repo, so they belong in a test that
  owns a sandbox connection, as any test of the host's that dispatches does.
  `stub_people/1`, `stub_grants/1` and `stub_mail/1` touch no repo.
  """

  import ExUnit.Assertions

  alias EhosContract.Auth.{Keys, SignIn, Signing}
  alias EhosContract.Auth.Testing.SignIn, as: StandIn

  @key {__MODULE__, :key}

  @doc """
  Imports `credential/3`, `recipient_credential/2`, `sign_in/3`, `sign_out/1`,
  `assert_every_entry_refuses/3`, `stub_people/1`, `stub_grants/1` and `stub_mail/1`.
  """
  defmacro __using__(_opts) do
    quote do
      import EhosContract.Auth.Testing
    end
  end

  @doc """
  A credential for `subject`, granting `capabilities` and, for scoped ones, the
  values in `scopes` — `%{capability => %{dimension => [value]}}`, as `scp` carries
  them.

  `opts` may name the key process (`keys:`), and what EHOS says of the call besides
  the subject: the client the credential was issued to (`client_id:`), and who acts
  for the subject (`act:`, as the `act` claim carries it). A test reads them back from
  what the application records:

      token = credential("u-anna", ["clinic.cancel_visit"], %{},
        client_id: "assistant", act: %{"sub" => "assistant-3"})

  Without them, the credential names no client.
  """
  @spec credential(String.t(), [String.t()], EhosContract.Actor.scopes(), keyword()) ::
          String.t()
  def credential(subject, capabilities, scopes \\ %{}, opts \\ []) do
    claims =
      %{}
      |> maybe_put("client_id", opts[:client_id])
      |> maybe_put("act", opts[:act])

    {token, _expires_at} = signed(subject, capabilities, scopes, opts, claims)
    token
  end

  @doc """
  The credential EHOS's reader presents to read `views` of the application's read
  models, as EHOS issues it: `ehos_subject_kind: "recipient"`, the export's capability
  alone, and `views` as its scope. A test of the export's door, or of a host's own route,
  uses it to show what the reader may and may not reach.

      token = recipient_credential(["clinic_payments"])

  `opts`: `subject:`, the recipient's principal (`"recipient-1"` by default), and
  `keys:`, as `credential/4` takes them.
  """
  @spec recipient_credential([String.t()], keyword()) :: String.t()
  def recipient_credential(views, opts \\ []) do
    export = EhosContract.EiExport.capability()
    subject = Keyword.get(opts, :subject, "recipient-1")

    claims = %{
      "ehos_subject_kind" => "recipient",
      "client_id" => "recipient:" <> Ecto.UUID.generate(),
      "act" => %{"sub" => "ei"}
    }

    {token, _expires_at} =
      signed(subject, [export], %{export => %{"view" => views}}, opts, claims)

    token
  end

  @doc """
  Signs a browser in as `subject`, holding `capabilities`, without EHOS: a session row
  whose credential for this application `credential/3` issued, as a sign-in through EHOS
  writes it. Returns the token the browser keeps; put it in the test's session under
  `EhosContract.Auth.Session.session_key/0`, and `EhosContract.Auth.Session` lets the
  request through, with the actor of that credential.

      token = sign_in("u-anna", ["clinic.record_payment"])

      conn =
        build_conn()
        |> Plug.Test.init_test_session(%{EhosContract.Auth.Session.session_key() => token})
        |> get("/visits/7")

  When no `EhosContract.Auth.SignIn` runs under the name, a stand-in is started there
  once per test run: it holds a client made for the test and never calls EHOS, and it
  keeps the name until the run ends. So a test that starts a sign-in child of its own
  gives it another `name:`, and passes that name here as `sign_in:` to sign in through
  it; a running child is used as it is.

  The credential is for this application alone, and lives ten minutes from
  `EhosContract.Clock.now/0`. Through the stand-in, a credential that must be renewed,
  because the test moved the clock past those ten minutes, and
  `EhosContract.Auth.Session.credential/3` for another application, answer
  `:ehos_unavailable`: renewing is EHOS's. Through a running child, renewing calls the
  EHOS it is configured with.

  `opts`: `scopes:`, as `credential/3` takes them; `sign_in:`, the child's name
  (`EhosContract.Auth.SignIn` by default); `keys:`, the key process. Raises as
  `credential/3` does without the key process or `pin_keys: true`.
  """
  @spec sign_in(String.t(), [String.t()], keyword()) :: String.t()
  def sign_in(subject, capabilities, opts \\ []) do
    opts = Keyword.validate!(opts, scopes: %{}, sign_in: SignIn, keys: Keys)
    {token, expires_at} = signed(subject, capabilities, opts[:scopes], keys: opts[:keys])
    :ok = StandIn.ensure_started(opts[:sign_in])

    {:ok, browser_token} = Signing.session(opts[:sign_in], subject, token, expires_at, "test")
    browser_token
  end

  @doc """
  Signs out the browser `sign_in/3` signed in: its session is deleted, and
  `EhosContract.Auth.Session` then treats the browser as signed out — a redirect to sign
  in for a page, 401 for anything else. Signing out twice is not an error.

      token = sign_in("u-anna", ["clinic.record_payment"])
      :ok = sign_out(token)

      conn =
        build_conn()
        |> Plug.Test.init_test_session(%{EhosContract.Auth.Session.session_key() => token})
        |> get("/visits/7")

      assert redirected_to(conn) =~ "/auth/ehos/sign-in"
  """
  @spec sign_out(String.t()) :: :ok
  def sign_out(browser_token), do: EhosContract.Auth.SignIn.Sessions.delete(browser_token)

  @doc """
  Calls each entry point in `entries` with a credential that grants every capability
  `contracts` declare but one, and asserts the refusal and its row, and that the engine
  wrote nothing. See the module's doc.

  `entries` maps each capability to its door, or to a list of its doors:

    * `fn token -> … end`, a door that takes a bearer credential: an HTTP route, a
      controller, a job that carries one. It gets the token `credential/3` signs.
    * `{:browser, fn browser_token -> … end}`, a page signed in through EHOS. It gets the
      token of a browser `sign_in/3` signed in, to put in the test's session under
      `EhosContract.Auth.Session.session_key/0`; it opens the page and sends its event.

  Each entry runs with a subject of its own. It passes when the decisions hold at least
  one `refused` row with `missing_capability` for that subject and capability — a page's
  mount that asks as well writes more, once for each time `live/2` mounts it — and the
  engine's log and `ehos_contract_commands` are as they were.

  A row from the mount counts the same as one from the event: on a page that asks at mount,
  the check passes even if the entry never sends its event. The entry has to send it.

      # post_command/2 and record_payment_on_page/1 are the host's own test helpers.
      assert_every_entry_refuses([Clinic.Contracts.VisitSettlement], %{
        "clinic.record_payment" => [
          &post_command(&1, "clinic.record_payment"),
          {:browser, &record_payment_on_page/1}
        ],
        "clinic.hand_over_visit" => &post_command(&1, "clinic.hand_over_visit")
      })

  `opts`: `scopes:`, the scopes every credential and browser carries, as `credential/3`
  takes them, so that a page whose mount reads a scoped query for another capability
  gets past it; `keys:`, the key process; `sign_in:`, the sign-in child the browsers are
  signed in through, as `sign_in/3` takes it. Raises `ArgumentError` on another option,
  and on an entry of another shape.
  """
  @spec assert_every_entry_refuses([module()] | module(), %{String.t() => entries()}, keyword()) ::
          :ok
  def assert_every_entry_refuses(contracts, entries, opts \\ []) when is_map(entries) do
    opts = Keyword.validate!(opts, scopes: %{}, keys: Keys, sign_in: SignIn)

    # `<name>.subscribe` is the application's, granted to it and never in a person's
    # credential, and no door of the host takes it.
    declared =
      contracts
      |> List.wrap()
      |> Enum.map(&EhosContract.Model.capabilities/1)
      |> Enum.reduce(%{}, &Map.merge(&2, &1))
      |> Enum.reject(fn {_capability, access} -> access.kind == :subscribe end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    missing = declared -- Map.keys(entries)
    unknown = Enum.sort(Map.keys(entries) -- declared)

    if missing != [] or unknown != [] do
      flunk(
        "every capability the contracts declare needs an entry point, and nothing else does\n" <>
          if(missing == [], do: "", else: "  no entry for: #{Enum.join(missing, ", ")}\n") <>
          if(unknown == [], do: "", else: "  not declared: #{Enum.join(unknown, ", ")}\n")
      )
    end

    repo = EhosContract.Config.fetch!(:repo)

    for capability <- declared,
        entry <- doors!(capability, Map.fetch!(entries, capability)) do
      refused!(repo, capability, entry, declared -- [capability], opts)
    end

    :ok
  end

  @typedoc "A capability's door, or its doors: see `assert_every_entry_refuses/3`."
  @type entries :: entry() | [entry(), ...]

  @typedoc "A door that takes a bearer credential, or a page signed in through EHOS."
  @type entry :: (String.t() -> any()) | {:browser, (String.t() -> any())}

  defp doors!(capability, entries) do
    entries = if is_list(entries), do: entries, else: [entries]

    valid? =
      entries != [] and
        Enum.all?(entries, fn
          fun when is_function(fun, 1) -> true
          {:browser, fun} when is_function(fun, 1) -> true
          _other -> false
        end)

    unless valid? do
      raise ArgumentError,
            "the entry for #{capability} is #{inspect(entries)}: give fn token -> … end, " <>
              "{:browser, fn browser_token -> … end}, or a list of them"
    end

    entries
  end

  defp refused!(repo, capability, entry, granted, opts) do
    subject = "ehos-contract-auth-test-#{System.unique_integer([:positive])}"
    scopes = Map.delete(opts[:scopes], capability)
    before = engine_rows(repo)

    door =
      case entry do
        {:browser, fun} ->
          fun.(sign_in(subject, granted, Keyword.put(opts, :scopes, scopes)))
          "the browser entry for #{capability}"

        fun ->
          fun.(credential(subject, granted, scopes, keys: opts[:keys]))
          "the entry point for #{capability}"
      end

    decisions =
      repo.query!(
        "SELECT outcome, reason FROM ehos_contract_auth_decisions " <>
          "WHERE subject = $1 AND capability = $2",
        [subject, capability]
      ).rows

    if decisions == [], do: flunk(never_asked(door, entry))

    assert ["refused", "missing_capability"] in decisions,
           "#{door} did not refuse: expected a refused row with missing_capability for a " <>
             "credential without the capability, and found #{inspect(decisions)}"

    assert engine_rows(repo) == before,
           "#{door} wrote to the engine's log or to ehos_contract_commands with a " <>
             "credential that does not grant it"
  end

  defp never_asked(door, {:browser, _fun}) do
    "#{door} never asked EhosContract.Auth: no decision was recorded for a browser signed " <>
      "in without the capability. Is `config :ehos_contract, authorizer: EhosContract.Auth` " <>
      "set? Then one of these stopped the event before dispatch:\n" <>
      "  - no session: the page answered 401 or a redirect to sign in, which the entry did " <>
      "not stop at, because the test's session does not hold the token under " <>
      "EhosContract.Auth.Session.session_key/0, or the page reads another sign-in child than " <>
      "`sign_in:` names\n" <>
      "  - the event never reached dispatch: the page hides its form from a person without " <>
      "the capability, so send the event with render_hook/3; or its handle_event/3 does not " <>
      "go through EhosContract.dispatch/3 or EhosContract.call/3\n" <>
      "  - an invalid changeset: a submit whose values do not validate stops before dispatch, " <>
      "so send values that would be valid"
  end

  defp never_asked(door, _fun) do
    "#{door} did not ask EhosContract.Auth: no decision was recorded for a credential " <>
      "without the capability. Is `config :ehos_contract, authorizer: EhosContract.Auth` " <>
      "set, and does the entry go through EhosContract.dispatch/3, EhosContract.call/3 or " <>
      "EhosContract.query/3?"
  end

  defp signed(subject, capabilities, scopes, opts, claims \\ %{}) do
    {private, public} = key()
    name = Keyword.get(opts, :keys, Keys)

    unless Process.whereis(name) do
      raise ArgumentError,
            "#{inspect(name)} is not running, so the test key has nowhere to be trusted: start " <>
              "EhosContract.Auth in the application's supervision tree, after its repo"
    end

    kid = Keys.pin(public, name)

    Signing.credential(
      private,
      kid,
      subject,
      capabilities,
      scopes,
      EhosContract.Clock.now(),
      claims
    )
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp engine_rows(repo) do
    for table <- ~w(ehos_contract_events ehos_contract_commands), into: %{} do
      [[count]] = repo.query!("SELECT count(*) FROM #{table}").rows
      {table, count}
    end
  end

  @doc """
  The people `EhosContract.Auth.Testing.People` answers for this test: a list, as
  `EhosContract.Auth.People.Directory.Static` takes it, or `{:error, reason}`, which
  every call then answers, as EHOS down (`:unavailable`) or not agreed (`:not_agreed`). Give a
  person `capabilities:` for `check/1` to say yes, and test both a no and `:unavailable`: they
  are different answers.

      stub_people([%{id: "6f1c0a1e-0000-4000-8000-000000000001", email: "ada@example.com", name: "Ada"}])
      stub_people({:error, :not_agreed})
  """
  @spec stub_people([map()] | {:error, EhosContract.Auth.People.reason()}) :: :ok
  def stub_people(people)
      when is_list(people) or
             (is_tuple(people) and tuple_size(people) == 2 and elem(people, 0) == :error and
                is_atom(elem(people, 1))) do
    Process.put({__MODULE__, :people}, people)
    :ok
  end

  @doc """
  What `EhosContract.Auth.Testing.Grants` answers for this test: `:made`, every grant and
  revocation made as `EhosContract.Auth.Grants.Local` makes them, which is also what it
  answers when a test says nothing; or `{:error, reason}`, which every call then answers.

      stub_grants({:error, :beyond_rule})
  """
  @spec stub_grants(:made | {:error, EhosContract.Auth.Grants.reason()}) :: :ok
  def stub_grants(answer)
      when answer == :made or
             (is_tuple(answer) and tuple_size(answer) == 2 and elem(answer, 0) == :error and
                is_atom(elem(answer, 1))) do
    Process.put({__MODULE__, :grants}, answer)
    :ok
  end

  @doc """
  What `EhosContract.Auth.Testing.Mail` answers for this test: `:sent`, every message
  taken as `EhosContract.Auth.Mail.Local` takes it, which is also what it answers when a
  test says nothing; or `{:error, reason}`, which every call then answers: an atom, or
  `{:beyond_agreement, reasons}` or `{:invalid, reasons}`. Stub a reason
  `EhosContract.Auth.Mail` documents: one it never answers is taken here, and only a
  Hammox mock of `EhosContract.Auth.Mail.Sender` refuses it. Each message still comes to the test as
  `{:ehos_mail, message}`.

      stub_mail({:error, :not_agreed})
      stub_mail({:error, {:beyond_agreement, ["to[0]: not a person of this company"]}})
  """
  @spec stub_mail(:sent | {:error, EhosContract.Auth.Mail.reason()}) :: :ok
  def stub_mail(answer)
      when answer == :sent or
             (is_tuple(answer) and tuple_size(answer) == 2 and elem(answer, 0) == :error and
                (is_atom(elem(answer, 1)) or
                   (is_tuple(elem(answer, 1)) and tuple_size(elem(answer, 1)) == 2 and
                      elem(elem(answer, 1), 0) in [:beyond_agreement, :invalid] and
                      is_list(elem(elem(answer, 1), 1))))) do
    Process.put({__MODULE__, :mail}, answer)
    :ok
  end

  # The test's process: the first of the `$callers` chain, which started the rest; this one
  # when it names none and is not an OTP process, as a test's is not; or none, for a server
  # the test did not start, whose mailbox would keep the message or log it whole.
  @doc false
  @spec test_process() :: pid() | nil
  def test_process do
    case Process.get(:"$callers", []) do
      [] -> if Process.get(:"$initial_call"), do: nil, else: self()
      callers -> List.last(callers)
    end
  end

  # What a test stubbed under `name`: in this process, or in the first of its `$callers`
  # that stubbed it, a LiveView's or a task's test. Only where test keys may be pinned, as
  # the sign-in stand-in: anywhere else a stand-in would answer for EHOS.
  @doc false
  @spec stubbed!(:people | :grants | :mail, term()) :: term()
  def stubbed!(name, default) do
    :ok = Keys.test_only!("EhosContract.Auth.Testing.People, .Grants and .Mail")

    key = {__MODULE__, name}

    Enum.find_value([self() | Process.get(:"$callers", [])], default, fn pid ->
      case Process.info(pid, :dictionary) do
        {:dictionary, dictionary} ->
          List.keyfind(dictionary, key, 0) |> then(&(&1 && elem(&1, 1)))

        nil ->
          nil
      end
    end)
  end

  # One key per test run: made on first use, kept in `:persistent_term`.
  defp key do
    case :persistent_term.get(@key, nil) do
      nil ->
        jwk = JOSE.JWK.generate_key({:okp, :Ed25519})
        {_, private} = JOSE.JWK.to_map(jwk)
        {_, public} = jwk |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
        :persistent_term.put(@key, {private, public})
        {private, public}

      pair ->
        pair
    end
  end
end
