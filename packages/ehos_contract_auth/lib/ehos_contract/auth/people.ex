defmodule EhosContract.Auth.People do
  # As agreed with EHOS: the application reads the company's people as itself, with OAuth's
  # client credentials grant and `private_key_jwt`, while a people manager agrees. The people API
  # and the client key's form are EHOS's. Issue #252.
  @moduledoc """
  The company's people, as EHOS holds them, read by the application itself: for a form
  that offers an employee instead of a text field. The application can also ask what those
  people may do in it: for a form that offers only the people who can do a task.

      # ehos.yaml
      schema: ehos.yaml/v9
      needs:
        people:
          list: application
          capabilities: check

      # config/runtime.exs
      config :ehos_contract_auth,
        issuer: System.fetch_env!("EHOS_ISSUER"),
        workload: [
          client_id: System.fetch_env!("EHOS_CLIENT_ID"),
          client_key_file: System.fetch_env!("EHOS_CLIENT_KEY_FILE")
        ]

      # the supervision tree
      children = [MyApp.Repo, EhosContract, EhosContract.Auth, EhosContract.Auth.Workload]

      # anywhere
      alias EhosContract.Auth.People

      {:ok, %{people: people, next: next}} = People.list(in: :application, q: "ad")
      {:ok, %{people: more, next: _}} = People.list(in: :application, after: next)
      {:ok, person} = People.get(id)
      {:ok, %{^id => may?}} = People.check(people: [id], capabilities: ["shop.approve_order"])

  EHOS gives a workload whose `ehos.yaml` asks for people its client id and key, whether or
  not it signs people in. Asking grants nothing: EHOS answers only once someone who manages
  people agrees, for that environment, and refuses from the next call after they withdraw.

  **Whose people a list holds.** `in: :company` is everyone in the company, and
  `in: :application` the people with a role in this application, in its environment. An
  application whose `ehos.yaml` gives `needs.people` as `list:` (`ehos.yaml/v9`) names one in
  each call of `list/1`. One that says `people: read` need not, and then lists the company.

  **An older EHOS is refused, not believed.** An EHOS that does not know the two lists ignores
  their names, and would answer `in: :application` with the whole company. A newer one says in
  each answer whose people it lists and for which capabilities. A call that names a list gives
  only an answer that says so, and `:unsupported` for one that does not.

  **A person** is an `EhosContract.Auth.People.Person`: `id`, `email`, `name` (or nil)
  and `state`. Store the `id`: it never changes, and it is the `sub` sign-in gives for
  the same person. An email can change and be given to someone else later.

  **The credential** is the application's own, which `EhosContract.Auth.Workload`
  takes, keeps and renews; its moduledoc says how. `EhosContract.Auth.People` as a child,
  with `config :ehos_contract_auth, :people`, are that process's older names, and still
  start it.

  **What a call answers when it does not answer people**, each an `{:error, reason}`
  a page can say in words:

    * `:not_agreed`: EHOS refuses the reading. No people manager has agreed for this
      environment, or the agreement was withdrawn, or the deployment no longer asks;
    * `:not_found`: `get/2` of an id that is no one's;
    * `:unknown_person`: `check/1` of an id that is no one's;
    * `:unknown_capability`: the version of the application that is in force does not declare
      a capability that `check/1` or `list/1` names. The log has EHOS's sentence, which names it;
    * `:unsupported`: this EHOS is older than what the call asks: a named list, or the check;
    * `:not_asked`: EHOS refuses the client the grant: its deployment asks for neither
      the people nor mail. One that asks for mail alone is `:not_agreed`;
    * `:rate_limited`: EHOS's limit on the token endpoint or the people API;
    * `:unavailable`: EHOS cannot be reached, fails, or answers what it never answers.
      The rest of the application goes on; only the list waits for EHOS, which keeps
      no copy of the people in the application.

  A call never raises or exits for what EHOS does, the process not running included.
  **None of these is a no.** Only `check/1`'s `false` says that a person does not hold the
  capabilities.

  **Another answer where EHOS gives none.** This module is EHOS's
  `EhosContract.Auth.People.Directory`. A page that asks `directory/0` instead gets the one
  the configuration names, so development, a release started without EHOS and tests
  answer without it:

      # config/dev.exs
      config :ehos_contract_auth, people_directory: EhosContract.Auth.People.Directory.Static

      # anywhere
      {:ok, %{people: people}} = EhosContract.Auth.People.directory().list(q: "ad")

  Each request to EHOS reads at most 1 MiB and ends after ten seconds, as sign-in's do.
  A call makes at most two requests for the people and waits for at most two
  credentials, so it answers within about forty seconds when EHOS hangs, and at once
  when it refuses.

  **In a transaction, give a deadline.** `deadline:`, in milliseconds, ends the whole call, the
  waits for a credential included, with `:unavailable`. Without one, a slow EHOS holds the
  transaction's database connection for as long as the call waits:

      People.check(people: [id], capabilities: ["shop.approve_order"], deadline: 2_000)
  """

  @behaviour EhosContract.Auth.People.Directory

  require Logger

  alias EhosContract.Auth.Choice
  alias EhosContract.Auth.People.Directory.{Static, Unconfigured}
  alias EhosContract.Auth.People.Person
  alias EhosContract.Auth.SignIn.Http
  alias EhosContract.Auth.Workload

  @deadline 10_000
  # EHOS's bound on `q`, in bytes, as its people API documents it.
  @max_q_bytes 2048
  # EHOS lists the invited and the joined to an application; the disabled only to a manager.
  @states ~w(invited joined)a
  # `all/1`'s pages, EHOS's largest, and the people it reads at most by default.
  @all_page 500
  @all_max 10_000
  @lists ~w(company application)a
  # EHOS's bounds on a check, and on the capabilities a list is filtered by.
  @max_checked 100
  @max_capabilities 20
  # The parameters EHOS's next page keeps from the request, which a cursor carries.
  @page_params ~w(in capability q state limit after)
  @checks "/api/v1/people/capability-checks"
  # EHOS's ids are UUIDs: anything else is no one's, and is not sent.
  @id ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  @typedoc "Why a call answered nothing about people. None of them is a no."
  @type reason ::
          :not_agreed
          | :not_found
          | :not_asked
          | :unknown_person
          | :unknown_capability
          | :unsupported
          | :rate_limited
          | :unavailable

  @typedoc """
  What `list/1` asks for, each optional: `in`, whose people, `:company` or `:application`;
  `capabilities`, 1 to 20 names, for only the people who hold each of them, with
  `in: :application` and without `state`; `q`, a prefix of the name or the email, at most
  2048 bytes; `state`, `:invited`, `:joined` or both (the default); `limit`, from 1 to 500
  (100 by default). Or `after:`, the `next` of the page before, which carries the rest; beside
  it only `in` and `capabilities`, which must be the ones it carries. EHOS never lists the disabled to an application. `deadline:`, in milliseconds, goes
  with any of them.
  """
  @type list_option ::
          {:in, :company | :application}
          | {:capabilities, [String.t()]}
          | {:q, String.t()}
          | {:state, :invited | :joined | [:invited | :joined]}
          | {:limit, 1..500}
          | {:after, String.t()}
          | call_option()

  @typedoc """
  What `check/1` takes: `people`, 1 to 100 ids, and `capabilities`, 1 to 20 names, each the
  name of this application, a dot, and the command, the query or the recording. Both are
  required. `deadline:`, in milliseconds, is not.
  """
  @type check_option ::
          {:people, [String.t()]} | {:capabilities, [String.t()]} | call_option()

  @typedoc "`deadline:`, the milliseconds the whole call may take, and the process to ask."
  @type call_option :: {:deadline, pos_integer()} | {:server, GenServer.server()}

  @doc false
  # The older name of `EhosContract.Auth.Workload` as a child, from before it served mail.
  def child_spec(opts), do: Workload.child_spec(opts)

  @doc """
  One page of the people, in the order of their email, and the cursor of the next page,
  `nil` on the last. The cursor carries the page's `in`, `capabilities`, `q`, `state` and
  `limit`: ask for the next page with `after:`, without `q:`, `state:` and `limit:`.

  **The cursor is not signed.** When it comes back from a browser, give `in:` and
  `capabilities:` again beside it: the call raises if the cursor carries another list or other
  capabilities. Without them, the cursor alone says whose people the page lists. A changed `q`,
  `state` or `limit` in it is not seen: a page that must hold these keeps the cursor on the server.

  Raises `ArgumentError` for an option it does not take, as documented in
  `t:list_option/0`.
  """
  @impl true
  @spec list([list_option()]) ::
          {:ok, %{people: [Person.t()], next: String.t() | nil}} | {:error, reason()}
  def list(opts \\ []) do
    {server, until, opts} = call_options!(opts)
    query = query!(opts)

    with {:ok, body, headers} <- read(server, "?" <> URI.encode_query(query), until),
         :ok <- the_list_named(query, body),
         {:ok, people} <- people(body) do
      {:ok, %{people: people, next: next(headers, query)}}
    end
  end

  @doc "The person `id` names, a disabled one included."
  @impl true
  @spec get(String.t(), [call_option()]) :: {:ok, Person.t()} | {:error, reason()}
  def get(id, opts \\ []) when is_binary(id) do
    {server, until} = get_options!(opts)
    id = String.downcase(id)

    with true <- id =~ @id || {:error, :not_found},
         {:ok, body, _headers} <- read(server, "/" <> id, until),
         %{"person" => person} <- body,
         {:ok, person} <- Person.from_map(person) do
      {:ok, person}
    else
      {:error, reason} -> {:error, reason}
      _other -> {:error, :unavailable}
    end
  end

  @doc """
  Whether each of the people named holds every one of the capabilities named, in this
  application and its environment, through any of their roles.

      ada = "6f1c0a1e-0000-4000-8000-000000000001"
      alan = "6f1c0a1e-0000-4000-8000-000000000002"

      {:ok, %{^ada => true, ^alan => false}} =
        EhosContract.Auth.People.check(
          people: [ada, alan],
          capabilities: ["shop.approve_order", "shop.read_order"]
        )

  The answer has each id as it was given. **`false` is EHOS's no**: the person has not
  joined, is disabled, or has no role that grants one of the capabilities. When EHOS cannot
  answer for even one person, the call is an `{:error, reason}` for all of them, never a
  `false`; an id that names nobody is `{:error, :unknown_person}`. Do not go on as if an
  error were a yes or a no.

  **`true` does not say "this record".** A role can grant a capability for some records
  only, and EHOS does not say so here. The application still decides when the person acts,
  with that person's own credential. EHOS also does not know who asks: check that the
  person who is signed in may give the task.

  Needs `capabilities: check` in `needs.people` of an `ehos.yaml/v9`, and a people manager's
  agreement to it. Raises `ArgumentError` for options it does not take, as documented in
  `t:check_option/0`.
  """
  @impl true
  @spec check([check_option()]) :: {:ok, %{String.t() => boolean()}} | {:error, reason()}
  def check(opts) do
    {given, capabilities} = check_options!(opts)
    {server, until, _checked} = call_options!(opts)
    ids = given |> Enum.map(&String.downcase/1) |> Enum.uniq()

    with true <- Enum.all?(ids, &(&1 =~ @id)) || {:error, :unknown_person},
         body = Jason.encode_to_iodata!(%{people: ids, capabilities: capabilities}),
         {:ok, body, _headers} <- call(server, :post, @checks, body, until),
         {:ok, holds} <- holds(body, ids) do
      {:ok, Map.new(given, &{&1, Map.fetch!(holds, String.downcase(&1))})}
    else
      # The route itself is missing: this EHOS is older than the check.
      {:error, :not_found} -> {:error, :unsupported}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  The `EhosContract.Auth.People.Directory` a page asks, read at each call:
  `config :ehos_contract_auth, people_directory:` when it is set. Otherwise this module
  when the workload is configured (`workload:`, or `people:`), and
  `EhosContract.Auth.People.Directory.Unconfigured` when it is not, so a release
  started without EHOS's credentials answers `:unavailable` rather than failing to start.

      # config/runtime.exs: nothing to choose; EHOS's credentials choose it
      if client_id = System.get_env("EHOS_CLIENT_ID") do
        config :ehos_contract_auth, workload: [client_id: client_id, client_key_file: ...]
      end

  Raises `ArgumentError` when it names `EhosContract.Auth.People.Directory.Static` or `EhosContract.Auth.Testing.People` while `workload:` (or `people:`) is
  configured, which is a release answering for EHOS, and when `people_directory:` names anything
  but a module that implements
  `EhosContract.Auth.People.Directory`.
  """
  @spec directory() :: module()
  def directory do
    Choice.choose!(%{
      key: :people_directory,
      behaviour: EhosContract.Auth.People.Directory,
      callbacks: [list: 1, get: 1],
      ehos?: Choice.workload?(),
      ehos: __MODULE__,
      unconfigured: Unconfigured,
      stand_ins: [Static, EhosContract.Auth.Testing.People],
      configured: "`workload:` (or `people:`)"
    })
  end

  @doc """
  Every person `directory/0` lists, page after page, in the order of their email. Takes
  `in:`, `capabilities:`, `q:` and `state:` as `list/1` does, and `max:`, the most people it reads, 10,000 by
  default: a company with more answers `{:error, :too_many}`, never a list cut short.
  `directory:` asks another `EhosContract.Auth.People.Directory`.

      {:ok, people} = EhosContract.Auth.People.all(in: :application, state: :joined)

  Fails with the reason of the page that failed, and with `:unavailable` when a page
  answers no one and still names a next one, or names the page just read, which would
  read for ever. Raises `ArgumentError` for an option it does not take.

  It reads the pages one after another, up to 21 with the default `max:`, each a call
  of `list/1`: when EHOS hangs, a call waits as `list/1` documents, so ask it outside a
  request a person waits on. `deadline:`, in milliseconds, ends the whole reading, not each
  page.
  """
  @spec all([
          {:in, :company | :application}
          | {:capabilities, [String.t()]}
          | {:q, String.t()}
          | {:deadline, pos_integer()}
          | {:state, :invited | :joined | [:invited | :joined]}
          | {:max, pos_integer()}
          | {:directory, module()}
        ]) :: {:ok, [Person.t()]} | {:error, reason() | :too_many}
  def all(opts \\ []) do
    {directory, opts} = Keyword.pop_lazy(opts, :directory, &directory/0)
    {max, opts} = Keyword.pop(opts, :max, @all_max)
    {deadline, opts} = Keyword.pop(opts, :deadline)

    unless is_integer(max) and max > 0 and
             Keyword.keys(opts) -- [:in, :capabilities, :q, :state] == [] do
      raise ArgumentError,
            "all/1 takes in:, capabilities:, q:, state:, max: (a positive integer), " <>
              "deadline: and directory:"
    end

    until = deadline |> deadline!() |> Workload.until()
    pages(directory, [{:limit, @all_page} | opts], until, max, [], 0)
  end

  defp pages(directory, opts, until, max, read, count) do
    with {:ok, timed} <- timed(opts, until),
         {:ok, %{people: people, next: next}} <- directory.list(timed) do
      count = count + length(people)
      read = [people | read]

      cond do
        count > max ->
          {:error, :too_many}

        is_nil(next) ->
          {:ok, read |> Enum.reverse() |> Enum.concat()}

        # Neither moves the count towards `max`, so either would read for ever.
        people == [] or next == opts[:after] ->
          Logger.warning("#{inspect(directory)} answered a page that leads nowhere")
          {:error, :unavailable}

        true ->
          pages(directory, [after: next], until, max, read, count)
      end
    end
  end

  # A page is given what is left of the whole reading; a directory of the host's own that takes no
  # `deadline:` is never given one it was not asked for.
  defp timed(opts, nil), do: {:ok, opts}

  defp timed(opts, until) do
    case until - System.monotonic_time(:millisecond) do
      left when left > 0 -> {:ok, opts ++ [deadline: left]}
      _ended -> {:error, :unavailable}
    end
  end

  ## The calls

  # An EHOS that does not know `in` and `capability` ignores them and answers the whole company, so
  # a query that names a list takes only an answer that says it is that list, for those
  # capabilities. The answer says it, not the version or the routes: while EHOS is upgraded or put
  # back, two versions answer in turn.
  defp the_list_named(query, body) do
    case {List.keyfind(query, "in", 0), body} do
      {nil, _body} ->
        :ok

      {{"in", list}, %{"list" => list, "capabilities" => named}} when is_list(named) ->
        if Enum.sort(named) == Enum.sort(asked_capabilities(query)),
          do: :ok,
          else: unexpected("a list for other capabilities")

      {_asked, %{"list" => _other}} ->
        unexpected("another list")

      {_asked, _body} ->
        Logger.warning("This EHOS does not say whose people a list holds: upgrade EHOS")
        {:error, :unsupported}
    end
  end

  defp asked_capabilities(query) do
    case List.keyfind(query, "capability", 0) do
      {"capability", names} -> names |> String.split(",") |> Enum.uniq()
      nil -> []
    end
  end

  defp read(server, rest, until), do: call(server, :get, "/api/v1/people" <> rest, nil, until)

  defp call(server, method, path, body, until) do
    case Workload.request(server, method, path, body, @deadline, until: until) do
      {:ok, {200, headers, body}} ->
        case Jason.decode(body) do
          {:ok, json} when is_map(json) -> {:ok, json, headers}
          _other -> unexpected("an answer that is not a JSON object")
        end

      {:ok, {status, _headers, body}} ->
        refusal(status, body)

      {:error, {:unreachable, reason}} ->
        unreachable(reason)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp unreachable(reason) do
    Logger.warning("EHOS's people API could not be reached: #{Http.describe(reason)}")
    {:error, :unavailable}
  end

  # A second 401 is EHOS refusing a credential it has just given: an answer it never gives.
  defp refusal(403, _body), do: {:error, :not_agreed}
  defp refusal(404, _body), do: {:error, :not_found}
  defp refusal(429, _body), do: {:error, :rate_limited}

  defp refusal(422, body) do
    case Jason.decode(body) do
      {:ok, %{"error" => "unknown_person"}} ->
        {:error, :unknown_person}

      {:ok, %{"error" => "unknown_capability", "message" => message}} ->
        Logger.warning("EHOS's people API refused a capability: #{inspect(message)}")
        {:error, :unknown_capability}

      # Such as a list that is not named by an application that must name one.
      {:ok, %{"error" => "invalid", "message" => message}} ->
        unexpected("status 422: #{inspect(message)}")

      _other ->
        unexpected("status 422")
    end
  end

  defp refusal(status, _body), do: unexpected("status #{status}")

  defp unexpected(what) do
    Logger.warning("EHOS's people API answered #{what}")
    {:error, :unavailable}
  end

  # The options `list/1` takes, or `ArgumentError` as it raises it: also how
  # `EhosContract.Auth.People.Directory.Static` holds a host's call to what EHOS takes, so
  # development fails where a release would.
  @doc false
  @spec list_options!([list_option()]) :: :ok
  def list_options!(opts) do
    {_server, _until, opts} = call_options!(opts)
    query!(opts)
    :ok
  end

  # The people, as given, and the capabilities `check/1` was given, or `ArgumentError`, held for
  # `EhosContract.Auth.People.Directory.Static` as `list_options!/1` is.
  @doc false
  @spec check_options!([check_option()]) :: {[String.t()], [String.t()]}
  def check_options!(opts) do
    {_server, _until, checked} = call_options!(opts)
    people = checked[:people]
    capabilities = checked[:capabilities]

    if Enum.sort(Keyword.keys(checked)) == [:capabilities, :people] and
         names?(people, @max_checked) and capabilities?(capabilities) do
      {people, capabilities}
    else
      raise ArgumentError,
            "check/1 takes people: (1 to #{@max_checked} ids), capabilities: (1 to " <>
              "#{@max_capabilities} names) and deadline: (milliseconds)"
    end
  end

  @doc false
  @spec get_options!([call_option()]) :: {GenServer.server(), integer() | nil}
  def get_options!(opts) do
    case call_options!(opts) do
      {server, until, []} -> {server, until}
      _other -> raise ArgumentError, "get/2 takes deadline: (milliseconds)"
    end
  end

  # What every call takes, taken out of `opts`: the process to ask, when the call ends, and the
  # rest.
  defp call_options!(opts) do
    {server, opts} = Keyword.pop(opts, :server, Workload)
    {deadline, opts} = Keyword.pop(opts, :deadline)
    {server, deadline |> deadline!() |> Workload.until(), opts}
  end

  defp deadline!(nil), do: nil
  defp deadline!(deadline) when is_integer(deadline) and deadline > 0, do: deadline

  defp deadline!(_other),
    do: raise(ArgumentError, "deadline: takes a positive number of milliseconds")

  # EHOS reads a list's capabilities between commas, so a name with one would be two.
  defp capabilities?(names),
    do: names?(names, @max_capabilities) and not Enum.any?(names, &String.contains?(&1, ","))

  defp names?([_ | _] = names, max),
    do:
      length(names) <= max and
        Enum.all?(names, &(is_binary(&1) and &1 != "" and String.valid?(&1)))

  defp names?(_other, _max), do: false

  # A cursor is a value a page may have handed a browser: what it carries is held to the same
  # rules as the options, and it must carry EHOS's `after`.
  # `in:` and `capabilities:` beside it are the list the page asks for, whatever the cursor says.
  defp query!(opts) do
    if Keyword.has_key?(opts, :after), do: next_query!(opts), else: first_query!(opts)
  end

  defp next_query!(opts) do
    {cursor, named} = Keyword.pop!(opts, :after)

    with true <- is_binary(cursor),
         {:ok, query} <- Base.url_decode64(cursor, padding: false),
         params = URI.decode_query(query),
         true <- Map.keys(params) -- @page_params == [],
         {after_key, params} when is_binary(after_key) and after_key != "" <-
           Map.pop(params, "after"),
         {:ok, carried} <- cursor_opts(params),
         true <- named == [] or same_list?(named, carried) do
      [{"after", after_key} | first_query!(carried)]
    else
      _bad ->
        raise ArgumentError,
              "after: takes the next of a page list/1 answered, and beside it only the in: and " <>
                "capabilities: of that page"
    end
  end

  defp same_list?(named, carried),
    do: list_of(named) == carried |> Keyword.take([:in, :capabilities]) |> list_of()

  # The names in any order, and one given twice, are the same filter.
  defp list_of(opts) do
    opts
    |> Enum.map(fn
      {:capabilities, [_ | _] = names} -> {:capabilities, names |> Enum.uniq() |> Enum.sort()}
      other -> other
    end)
    |> Enum.sort()
  end

  defp first_query!(opts) do
    # EHOS filters by capabilities only the application's list, whose holders have all joined.
    if opts[:capabilities] != nil and (opts[:in] != :application or opts[:state] != nil),
      do: bad!()

    # An empty search box: EHOS refuses an empty prefix, and it would match everyone.
    opts
    |> Enum.reject(&(&1 == {:q, ""}))
    |> Enum.map(fn
      {:in, list} when list in @lists ->
        {"in", Atom.to_string(list)}

      {:capabilities, names} ->
        if capabilities?(names), do: {"capability", Enum.join(names, ",")}, else: bad!()

      {:q, q} when is_binary(q) and byte_size(q) <= @max_q_bytes ->
        {"q", q}

      {:state, states} when states != [] ->
        states = List.wrap(states)

        if Enum.all?(states, &(&1 in @states)),
          do: {"state", Enum.join(states, ",")},
          else: bad!()

      {:limit, limit} when is_integer(limit) and limit in 1..500 ->
        {"limit", Integer.to_string(limit)}

      _other ->
        bad!()
    end)
  end

  defp cursor_opts(params) do
    Enum.reduce_while(params, {:ok, []}, fn
      {"in", list}, {:ok, opts} ->
        case Enum.find(@lists, &(Atom.to_string(&1) == list)) do
          nil -> {:halt, :error}
          list -> {:cont, {:ok, [{:in, list} | opts]}}
        end

      {"capability", names}, {:ok, opts} ->
        {:cont, {:ok, [{:capabilities, String.split(names, ",")} | opts]}}

      {"q", q}, {:ok, opts} ->
        {:cont, {:ok, [{:q, q} | opts]}}

      {"state", states}, {:ok, opts} ->
        named =
          for name <- String.split(states, ","), state <- @states, "#{state}" == name, do: state

        if length(named) == length(String.split(states, ",")),
          do: {:cont, {:ok, [{:state, named} | opts]}},
          else: {:halt, :error}

      {"limit", limit}, {:ok, opts} ->
        case Integer.parse(limit) do
          {limit, ""} -> {:cont, {:ok, [{:limit, limit} | opts]}}
          _other -> {:halt, :error}
        end
    end)
  end

  defp bad!,
    do:
      raise(
        ArgumentError,
        "list/1 takes in: (:company, :application), capabilities: (1 to #{@max_capabilities} " <>
          "names, with in: :application and without state:), q: (at most #{@max_q_bytes} " <>
          "bytes), state: (:invited, :joined), limit: (1..500), or after:; and deadline:"
      )

  defp people(%{"people" => people}) when is_list(people) do
    people
    |> Enum.reduce_while([], fn person, acc ->
      case Person.from_map(person) do
        {:ok, person} -> {:cont, [person | acc]}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      :error -> unexpected("a person it never writes")
      people -> {:ok, Enum.reverse(people)}
    end
  end

  defp people(_body), do: unexpected("no people")

  # EHOS answers each person it was asked about once. Anything else, one person missing
  # included, is no answer: a caller would read the gap as a no.
  defp holds(%{"checks" => checks}, ids) when is_list(checks) do
    holds =
      for %{"person" => id, "holds_all" => holds?} when is_boolean(holds?) <- checks,
          into: %{},
          do: {id, holds?}

    if length(checks) == length(ids) and Enum.sort(Map.keys(holds)) == Enum.sort(ids),
      do: {:ok, holds},
      else: unexpected("other checks than it was asked for")
  end

  defp holds(_body, _ids), do: unexpected("no checks")

  # EHOS's `Link: <…?q=…&after=…>; rel="next"`: its query, the page's parameters and the
  # cursor, becomes the next cursor. The address is never followed: the issuer's is rebuilt
  # from the configuration. The list and the capabilities are the request's own, so a next page
  # can never be of a wider list than the first.
  defp next(headers, asked) do
    with {_name, value} <-
           Enum.find(headers, fn {name, _value} -> String.downcase(to_string(name)) == "link" end),
         [_all, url] <- Regex.run(~r/<([^>]*)>\s*;\s*rel="next"/, to_string(value)),
         %URI{query: query} when is_binary(query) <- URI.parse(url),
         params = Map.take(URI.decode_query(query), @page_params),
         true <- Map.has_key?(params, "after") do
      params
      |> Map.drop(["in", "capability"])
      |> Map.merge(asked |> Map.new() |> Map.take(["in", "capability"]))
      |> URI.encode_query()
      |> Base.url_encode64(padding: false)
    else
      _none -> nil
    end
  end
end
