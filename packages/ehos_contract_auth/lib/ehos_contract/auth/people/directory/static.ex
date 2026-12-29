defmodule EhosContract.Auth.People.Directory.Static do
  @moduledoc """
  The people the configuration lists, for development: an
  `EhosContract.Auth.People.Directory` that never calls EHOS.

      # config/dev.exs
      config :ehos_contract_auth,
        people_directory: EhosContract.Auth.People.Directory.Static

      config :ehos_contract_auth, EhosContract.Auth.People.Directory.Static,
        people: [
          %{id: "6f1c0a1e-0000-4000-8000-000000000001", email: "ada@example.com", name: "Ada Lovelace"},
          %{id: "6f1c0a1e-0000-4000-8000-000000000002", email: "alan@example.com"}
        ]

  A person is a map with `id` and `email`, and optionally `name`, `state` (`:invited`,
  `:joined` when not given, or `:disabled`), `application` and `capabilities`; or an
  `EhosContract.Auth.People.Person`. An id is read in lower case, as EHOS's are. Nobody when
  `people:` is not set.

    * `application: false` is a person with no role in the application, whom
      `list(in: :application)` leaves out. Everyone else has one.
    * `capabilities:` lists the names the person's roles grant here, none when not given, for
      `check/1` and `list(capabilities: …)`.

          %{id: "…", email: "ada@example.com", capabilities: ["shop.approve_order"]}

  `list/1` reads options as EHOS does: `in:`; `capabilities:`, the joined who hold each; `q:`,
  a prefix of the name or the email, either case; `state:`, the invited, the joined or both,
  never the disabled. It answers every person that matches on one page, in the order of their
  email, whatever `limit:` says, and so a well-formed `after:` answers an empty page. `get/1`
  finds a disabled person too. `deadline:` is taken and changes nothing.

  Two things only EHOS says: that nobody agreed, and `:unknown_capability`. This module does
  not know what the application's contracts declare, so a misspelt name is a `false` here.

  `list/2`, `get/3` and `check/2` answer the same over the people given instead of the
  configured, and so does `get/2` given a list of them that is not empty. An empty list is no
  options, so `get/2` then answers over the configured people: give people with `get/3`.

  Raises `ArgumentError` where `EhosContract.Auth.People` raises, a `limit:` out of
  its range included, so development fails where a release would; and for a person who is
  not one of the shapes above, without the person's values in the message.
  """

  @behaviour EhosContract.Auth.People.Directory

  alias EhosContract.Auth.People
  alias EhosContract.Auth.People.Person

  @listed ~w(invited joined)a

  @impl true
  @doc "The configured people `opts` match, on one page."
  @spec list([People.list_option()]) ::
          {:ok, %{people: [Person.t()], next: nil}}
  def list(opts \\ []), do: list(opts, configured())

  @impl true
  @doc "The configured person `id` names."
  @spec get(String.t()) :: {:ok, Person.t()} | {:error, :not_found}
  def get(id), do: get(id, [], configured())

  @impl true
  @doc "The configured person `id` names; or, given people instead of options, theirs."
  @spec get(String.t(), [People.call_option()] | [map() | Person.t()]) ::
          {:ok, Person.t()} | {:error, :not_found}
  def get(id, [person | _] = people) when is_map(person), do: get(id, [], people)
  def get(id, opts), do: get(id, opts, configured())

  @impl true
  @doc """
  Whether each of the people named holds every one of the capabilities, over the configured
  people. An id that none of them has makes the whole call `{:error, :unknown_person}`.
  """
  @spec check([People.check_option()]) ::
          {:ok, %{String.t() => boolean()}} | {:error, :unknown_person}
  def check(opts), do: check(opts, configured())

  @doc "The people of `people` that `opts` match, on one page."
  @spec list([People.list_option()], [map() | Person.t()]) ::
          {:ok, %{people: [Person.t()], next: nil}}
  def list(opts, people) when is_list(opts) and is_list(people) do
    People.list_options!(opts)
    entries = Enum.map(people, &entry!/1)

    listed =
      if Keyword.has_key?(opts, :after) do
        []
      else
        q = opts |> Keyword.get(:q, "") |> String.downcase()
        states = opts |> Keyword.get(:state, @listed) |> List.wrap()

        entries
        |> Enum.filter(&(in_list?(&1, opts[:in]) and holds_all?(&1, opts[:capabilities])))
        |> Enum.map(& &1.person)
        |> Enum.filter(&(&1.state in states and &1.state in @listed and matches?(&1, q)))
        |> Enum.sort_by(&String.downcase(&1.email))
      end

    {:ok, %{people: listed, next: nil}}
  end

  @doc "The person of `people` that `id` names."
  @spec get(String.t(), [People.call_option()], [map() | Person.t()]) ::
          {:ok, Person.t()} | {:error, :not_found}
  def get(id, opts, people) when is_binary(id) and is_list(opts) and is_list(people) do
    People.get_options!(opts)

    case find(Enum.map(people, &entry!/1), id) do
      nil -> {:error, :not_found}
      entry -> {:ok, entry.person}
    end
  end

  @doc """
  Whether each of the people named holds every one of the capabilities, over `people`. An id
  that none of them has makes the whole call `{:error, :unknown_person}`.

      ada = "6f1c0a1e-0000-4000-8000-000000000001"

      {:ok, %{^ada => true}} =
        EhosContract.Auth.People.Directory.Static.check(
          [people: [ada], capabilities: ["shop.approve_order"]],
          [%{id: ada, email: "ada@example.com", capabilities: ["shop.approve_order"]}]
        )
  """
  @spec check([People.check_option()], [map() | Person.t()]) ::
          {:ok, %{String.t() => boolean()}} | {:error, :unknown_person}
  def check(opts, people) when is_list(opts) and is_list(people) do
    {ids, capabilities} = People.check_options!(opts)
    entries = Enum.map(people, &entry!/1)
    found = Map.new(ids, &{&1, find(entries, &1)})

    if Enum.any?(found, fn {_id, entry} -> is_nil(entry) end),
      do: {:error, :unknown_person},
      else: {:ok, Map.new(found, fn {id, entry} -> {id, holds_all?(entry, capabilities)} end)}
  end

  defp find(entries, id) do
    id = String.downcase(id)
    Enum.find(entries, &(&1.person.id == id))
  end

  defp in_list?(entry, :application), do: entry.application
  defp in_list?(_entry, _company), do: true

  # As EHOS answers: only a person who has joined, and is not disabled, holds anything.
  defp holds_all?(_entry, nil), do: true

  defp holds_all?(entry, capabilities),
    do: entry.person.state == :joined and Enum.all?(capabilities, &(&1 in entry.capabilities))

  defp configured do
    :ehos_contract_auth |> Application.get_env(__MODULE__, []) |> Keyword.get(:people, [])
  end

  defp matches?(_person, ""), do: true

  defp matches?(%Person{email: email, name: name}, q),
    do:
      String.starts_with?(String.downcase(email), q) or
        String.starts_with?(String.downcase(name || ""), q)

  @states ~w(invited joined disabled)a

  # A person, and what only this module is told about them.
  defp entry!(%Person{} = person), do: %{person: person, application: true, capabilities: []}

  defp entry!(given) do
    person = person!(given)
    application = Map.get(given, :application, true)
    capabilities = Map.get(given, :capabilities, [])

    # A capability comes from a role in the application, so nobody without one holds any.
    unless is_boolean(application) and is_list(capabilities) and
             Enum.all?(capabilities, &is_binary/1) and (application or capabilities == []),
           do: bad_person!(given)

    %{person: person, application: application, capabilities: capabilities}
  end

  defp person!(%{id: id, email: email} = person) when is_binary(id) and is_binary(email) do
    name = Map.get(person, :name)
    state = Map.get(person, :state, :joined)

    unless (is_nil(name) or is_binary(name)) and state in @states, do: bad_person!(person)
    %Person{id: String.downcase(id), email: email, name: name, state: state}
  end

  defp person!(other), do: bad_person!(other)

  # The keys only: a person's values are personal data, and would reach a crash report.
  defp bad_person!(other) do
    keys = if is_map(other), do: other |> Map.keys() |> inspect(), else: "no map"

    raise ArgumentError,
          "a person is a map with id: and email:, each a string, name: a string or nil, " <>
            "state: :invited, :joined or :disabled, application: true or false, and " <>
            "capabilities: a list of names, none with application: false (given the keys #{keys})"
  end
end
