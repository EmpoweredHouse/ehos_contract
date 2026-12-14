defmodule EhosContract.Actor do
  @moduledoc """
  Who issues a command, asks a query or records an event.

  **What an actor may do is decided by where the call comes from**:

    * **A credential's actor** comes through the application's door. Whoever verified
      the credential builds it, `ehos_contract_auth` for EHOS's, with `subject`,
      `capabilities` and `scopes` exactly as the credential carries them in `sub`,
      `cap` and `scp`. Everything it does is asked of the `EhosContract.Authorizer`.
    * **A `:system` actor of the domain** is the application's own code: a job, an
      import. It is held to the contract and may do what the declarations whose
      `by:` or `recorded_by:` name it allow. It carries no capabilities, since no
      credential was issued to it.
    * **The domain's `:seed` actor** is the application's own code loading sample
      data, in an environment made for previews. No declaration names it: it may
      issue every command and record every event some person of the domain may, in
      every scope, except what the domain lists in its `not_seeded:`, and record the
      events of an inbound external system that its `records:` lists. It may not ask
      a query, and may not issue a command kept for the person its unit names
      (`actor_is:`). It acts only in the seed run, or, outside EHOS, under Mix in
      `:dev` or `:test` where the configuration allows it (`EhosContract.SeedRun`).

  One more kind, a reaction's, is made by the engine when a policy dispatches, and is
  held to what the reaction's `issues:` names. Nothing outside the engine builds one.

  A credential's actor also says through which client the call came, and who acts
  for the subject when someone else does: the credential's `client_id` and `act`.
  Neither changes what the actor may do. Both are written with every event the call
  appends and on the row each command leaves, so the log can say that an assistant,
  and not the person, issued a command. An actor without them, the application's own
  or a credential that names no client, writes neither.

  An actor never carries personal data beyond the credential's subject and the
  subjects in its `act`, opaque identifiers: they are written to the log with every
  event.
  """

  # Who acts, and what decides what they may (v2 §11, D14; the note of 26 September
  # 2026 on where the call comes from).

  defstruct [:kind, :subject, :name, :client_id, :act, capabilities: MapSet.new(), scopes: %{}]

  # How deep an `act` chain may go: one party acting for the subject, another for that
  # one, and so on (#768). EHOS issues one level; four leave room without letting a
  # credential write an unbounded map into every row.
  @max_act_depth 4

  # The longest `client_id`, or `sub` or `client_id` of an `act`, in bytes (#768).
  @max_name_bytes 255

  @typedoc """
  The values a credential grants a scoped capability, per dimension, as sorted
  strings: `%{"fulfilment.open_pick_lists_for_warehouse" => %{"warehouse_id" => ["7"]}}`.
  """
  @type scopes :: %{String.t() => %{String.t() => [String.t()]}}

  @typedoc """
  Who acts for the subject, as a credential's `act` claim says (RFC 8693, section 4.1): the
  party's `"sub"`, its `"client_id"` when it has one, and its own `"act"` when another
  party acts for it in turn.
  """
  @type act :: %{required(String.t()) => String.t() | act()}

  @typedoc "An actor. Build one with `credential/4`, `system/1` or `seed/1`."
  @type t :: %__MODULE__{
          kind: :credential | :system | :seed | :reaction,
          subject: String.t() | nil,
          name: atom() | {atom(), atom()} | nil,
          client_id: String.t() | nil,
          act: act() | nil,
          capabilities: MapSet.t(String.t()),
          scopes: scopes()
        }

  @doc """
  The actor of a verified credential: its subject, the capabilities it grants and
  the values of each scoped one, as the credential carries them.

      EhosContract.Actor.credential("u-81", ["fulfilment.open_pick_lists_for_warehouse"],
        %{"fulfilment.open_pick_lists_for_warehouse" => %{"warehouse_id" => ["7"]}})

  Nothing here verifies anything: an actor built from a credential nobody checked
  is a hole the host opened, and the one place that builds these from a request
  is the package that verifies the credential.

  `opts` take what the credential says about the call besides its subject:

    * `client_id:` the client the credential was issued to, a non-empty string.
    * `act:` who acts for the subject, as the `act` claim carries it:
      `%{"sub" => "assistant-3", "client_id" => "assistant"}`. Of each level only
      `"sub"`, `"client_id"` and the nested `"act"` are kept, at most 4 levels deep.

      EhosContract.Actor.credential("u-81", ["billing.cancel_invoice"], %{},
        client_id: "assistant", act: %{"sub" => "assistant-3"})

  Neither decides what the actor may do, and neither changes its label: a retry
  through another client is the same subject's command.

  A blank subject raises: the subject is the actor's label and the space its
  idempotency keys live in, so a blank one would make every such credential one
  actor. A `client_id` that is not a non-empty string, an `act` without a non-empty
  `"sub"` at some level or deeper than 4, a NUL in any of these names, a name or a
  subject longer than 255 bytes, and an option it does not take raise too.
  """
  @spec credential(String.t(), [String.t()] | MapSet.t(String.t()), scopes(), [
          {:client_id, String.t() | nil} | {:act, act() | nil}
        ]) :: t()
  def credential(subject, capabilities, scopes \\ %{}, opts \\ []) when is_binary(subject) do
    capabilities = MapSet.new(capabilities)
    # A misspelt option would leave the log without the client, and nothing would say so.
    opts = Keyword.validate!(opts, [:client_id, :act])

    # The subject is who the actor is: its label in the log, and the space its
    # idempotency keys live in. An empty one would be one actor for every credential
    # that has it. The bound is the one `client_id` has: past about 2.7 KB the index of
    # a row that names the subject refuses its insert (#771).
    subject = name!(subject, "a credential's subject")

    unless Enum.all?(capabilities, &is_binary/1) and scopes?(scopes) do
      raise ArgumentError,
            "a credential's capabilities are strings, and its scopes map a capability to " <>
              "%{dimension => [value]}, all strings, as the credential carries them"
    end

    %__MODULE__{
      kind: :credential,
      subject: subject,
      capabilities: capabilities,
      scopes: scopes,
      client_id: client_id!(Keyword.get(opts, :client_id)),
      act: act!(Keyword.get(opts, :act), 1)
    }
  end

  @doc """
  A `:system` actor of the domain, by its name: the application's own code acting
  as it. `EhosContract.dispatch/3` checks that the domain declares it `:system` and
  that the declaration names it.
  """
  @spec system(atom()) :: t()
  def system(name) when is_atom(name) and name not in [nil, true, false],
    do: %__MODULE__{kind: :system, name: name}

  @doc """
  The domain's `:seed` actor, by its name: the application's own code loading sample
  data as it.

      EhosContract.Actor.seed(:sample_data)

  `EhosContract.dispatch/3` and `EhosContract.record/3` refuse it with
  `:outside_seed_run` in a process that is not the seed run, as `EhosContract.SeedRun`
  says, before anything else. In the seed run they check that the domain declares it
  `:seed`, and permit it a command, and an event, that a `:human` actor of the domain
  may use and the domain's `not_seeded:` does not name. `EhosContract.record/3` also
  permits it an event that its `records:` names, if the event rests on an `:inbound`
  external system and `not_seeded:` does not name it. They refuse `:not_declared` for a
  query, for another declaration no person may use, and for a command with
  `actor_is:`, since the seed is no person. No `EhosContract.Authorizer` is asked.

  The log labels it `system:<name>`, as a `:system` actor of the same name, so a seed
  that ran as a `:system` actor replays to the same idempotency key and label.
  """
  @spec seed(atom()) :: t()
  def seed(name) when is_atom(name) and name not in [nil, true, false],
    do: %__MODULE__{kind: :seed, name: name}

  @doc false
  @spec reaction(atom(), atom()) :: t()
  def reaction(kind, name) when is_atom(kind) and is_atom(name),
    do: %__MODULE__{kind: :reaction, name: {kind, name}}

  # How the actor is written to the log and to `_commands` (v2 §10.3): `"actor:<subject>"`
  # for a credential's, `"system:<name>"`, or `"<reaction kind>:<name>"`. The seed's is a
  # system's, so a seed that ran as a `:system` actor of the same name replays to the
  # same commands (#683).
  # Called by dispatcher.ex, personal.ex, v01.ex.
  @doc false
  @spec label(t()) :: String.t()
  def label(%__MODULE__{kind: :credential, subject: subject}), do: "actor:#{subject}"

  def label(%__MODULE__{kind: kind, name: name}) when kind in [:system, :seed],
    do: "system:#{name}"

  def label(%__MODULE__{kind: :reaction, name: {kind, name}}), do: "#{kind}:#{name}"

  # What the log keeps of the call besides the label (#768): the client and who acts
  # for the subject, as string keys, only those the actor has. Called by
  # dispatcher.ex and personal.ex for an event's metadata.
  @doc false
  @spec recorded(t()) :: %{optional(String.t()) => String.t() | act()}
  def recorded(%__MODULE__{} = actor) do
    %{}
    |> put_present("client_id", actor.client_id)
    |> put_present("act", actor.act)
  end

  defp scopes?(scopes) when is_map(scopes) do
    Enum.all?(scopes, fn
      {capability, dimensions} when is_binary(capability) and is_map(dimensions) ->
        Enum.all?(dimensions, fn {dimension, values} ->
          is_binary(dimension) and is_list(values) and Enum.all?(values, &is_binary/1)
        end)

      _ ->
        false
    end)
  end

  defp scopes?(_), do: false

  defp client_id!(nil), do: nil

  defp client_id!(client_id) when is_binary(client_id) do
    name!(client_id, "a credential's client_id")
  end

  defp client_id!(_other),
    do: raise(ArgumentError, "a credential's client_id is a string")

  defp act!(nil, _depth), do: nil

  defp act!(_act, depth) when depth > @max_act_depth,
    do: raise(ArgumentError, "a credential's act is at most #{@max_act_depth} levels deep")

  # Only what names a party is kept: whatever else a level carries is not written to
  # every row of the log.
  defp act!(%{"sub" => sub} = act, depth) when is_binary(sub) do
    %{"sub" => name!(sub, "an act's sub")}
    |> put_present("client_id", client_id!(Map.get(act, "client_id")))
    |> put_present("act", act!(Map.get(act, "act"), depth + 1))
  end

  defp act!(_other, _depth),
    do: raise(ArgumentError, "a credential's act is a map with a sub, as a string")

  # A NUL and bytes that are not UTF-8 are refused too: no text column and no `jsonb`
  # value holds them, and the row every call writes would fail. The length is bounded
  # as an idempotency key's is, since every row of the call copies the name.
  defp name!(name, what) do
    cond do
      not String.valid?(name) ->
        raise ArgumentError, "#{what} is UTF-8"

      String.trim(name) == "" ->
        raise ArgumentError, "#{what} is not blank"

      String.contains?(name, <<0>>) ->
        raise ArgumentError, "#{what} holds no NUL"

      byte_size(name) > @max_name_bytes ->
        raise ArgumentError, "#{what} is at most #{@max_name_bytes} bytes"

      true ->
        name
    end
  end

  defp put_present(map, _key, nil), do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)
end
