defmodule EhosContract.Personal do
  @moduledoc """
  Personal data in the log: each subject's data key, and the personal
  fields of events sealed with it.

  **A key per subject.** A subject — a person whose data may be erased, `subject
  :patient` in the domain — gets a data key, 32 random bytes, the first time an
  event carries its personal data. The key is stored in
  `ehos_contract_subject_keys` only wrapped by `EhosContract.Vault`. It is made
  and wrapped before the append lock and stored under it, so two dispatches never
  create two and no writer waits on the vault. Deleting a
  subject's keys is what erases it: every personal field sealed with them reads
  back as `EhosContract.Erased`.

  **A sealed field.** Its value in the log's form is JSON-encoded and encrypted with
  AES-256-GCM under the subject's key: a 12-byte random IV, and as additional data
  `type|field|subject|key_version`, so a ciphertext cannot be moved to another
  event type, field or subject. It is stored as
  `{"$eh": "enc1", "k": key_version, "d": base64(iv <> tag <> ciphertext)}`. The
  subject's id stays in the clear in its own field: the log says whose data it was.

  **No cache.** Keys are read for one batch of events and dropped with it: a cache
  on another node would outlive an erasure.

  **Erasure** (`erase/3`) is one transaction under the append lock: the subject's
  keys are deleted, its erasure recorded, and `ehos_contract.subject_erased`
  appended — with the subject's type and id, nothing personal — and every read model
  delivered in the transaction that projects personal data forgets the subject
  through its `forget/2`. A read model fed from the log after the transaction gets
  the same event in order. From then on no event carrying the subject's personal
  data is appended: dispatch refuses it with `{:error, :subject_erased}`, since
  another key would make new data readable again.
  """

  import Ecto.Query

  alias EhosContract.{
    Actor,
    Clock,
    Codec,
    Consumer,
    Erased,
    Implementations,
    Registry,
    Store,
    SubscriptionRecord,
    Vault
  }

  alias EhosContract.Subscription.Runner

  require Logger

  @keys "ehos_contract_subject_keys"
  @erasures "ehos_contract_erasures"
  @erased "ehos_contract.subject_erased"
  # How many times the boot takes the samples of the master keys while a rewrap moves
  # the data keys under it.
  @check_rounds 3

  @typedoc "A subject: its type, as the domain declares it, and its id."
  @type subject :: {atom(), String.t()}

  @typedoc "Data keys for reading, by subject type, subject id and key version."
  @type keys :: %{{String.t(), String.t(), pos_integer()} => binary()}

  @typedoc "Data keys for writing: the newest version of each subject's key."
  @type current_keys :: %{{String.t(), String.t()} => {pos_integer(), binary()}}

  # Whether `model`, a contract's, declares an event with a personal field, at any depth.
  @doc false
  @spec declares?(map()) :: boolean()
  def declares?(model) do
    values = Codec.values(model.domain)
    Enum.any?(model.events, &Codec.personal?(&1.fields, values))
  end

  # The type of the event `erase/3` appends.
  # Called by consumer.ex, implementations.ex, undeclared_types.ex.
  @doc false
  @spec erased_type() :: String.t()
  def erased_type, do: @erased

  # The contract name the event `erase/3` appends is filed under: the library's own, as
  # its type begins with, since no contract declares it (plan DD, ID4, #178).
  # Called by undeclared_types.ex.
  @doc false
  @spec erased_contract() :: String.t()
  def erased_contract, do: "ehos_contract"

  @typedoc """
  What dispatch read and wrapped before the append lock: the subjects' newest
  keys, and a new key, already wrapped, for each subject that has none.
  """
  @type prepared :: %{
          subjects: [subject()],
          existing: current_keys(),
          created: %{
            {String.t(), String.t()} => {pos_integer(), binary(), Vault.kek_id(), binary()}
          }
        }

  # The first half of `for_writing/2`, before the append lock: reads and unwraps the
  # subjects' keys, and makes and wraps a key for each subject without one. Every
  # call to the vault — a KMS's network round trip — happens here, so no writer
  # waits on it.
  # Called by dispatcher.ex.
  @doc false
  @spec prepare(module(), [subject()]) :: prepared()
  def prepare(repo, subjects) do
    existing =
      repo
      |> for_reading(subjects)
      |> Enum.group_by(fn {{type, id, _v}, _key} -> {type, id} end)
      |> Map.new(fn {subject, keys} ->
        {{_, _, version}, key} = Enum.max_by(keys, fn {{_, _, v}, _} -> v end)
        {subject, {version, key}}
      end)

    missing =
      for {type, id} <- subjects,
          not Map.has_key?(existing, {Atom.to_string(type), id}),
          uniq: true,
          do: {type, id}

    # An erased subject has no key, and gets none: `for_writing/2` refuses it under
    # the lock, and a key made here would be a vault call for nothing.
    erased = erased_among(repo, missing)

    created =
      for {type, id} <- missing,
          subject = {Atom.to_string(type), id},
          not MapSet.member?(erased, subject),
          into: %{} do
        {type, id} = subject
        key = :crypto.strong_rand_bytes(32)
        {kek_id, wrapped} = Vault.wrap(key, context(type, id, 1))
        {subject, {1, key, kek_id, wrapped}}
      end

    %{subjects: subjects, existing: existing, created: created}
  end

  # The second half, under the append lock: stores the keys `prepare/2` made, and
  # returns the newest key of each subject. Creating them here is what keeps two
  # dispatches from creating two keys for one subject. `{:error, :subject_erased}`
  # when one of the subjects is erased, and then nothing is stored: asked under the
  # lock, so no erasure commits between the answer and the append.
  # Called by dispatcher.ex.
  @doc false
  @spec for_writing(module(), prepared()) :: {:ok, current_keys()} | {:error, :subject_erased}
  def for_writing(repo, prepared) do
    # A subject with a key that `prepare/2` read has no key under a destroyed master key,
    # while each subject has one key version: only the others are asked, under the lock.
    unkeyed =
      Enum.reject(prepared.subjects, fn {type, id} ->
        Map.has_key?(prepared.existing, {Atom.to_string(type), id})
      end)

    if MapSet.size(lost_among(repo, unkeyed)) == 0 and
         MapSet.size(recorded_among(repo, prepared.subjects)) == 0,
       do: {:ok, store(repo, prepared)},
       else: {:error, :subject_erased}
  end

  defp store(repo, %{existing: existing, created: created} = prepared) do
    rows =
      for {{type, id}, {version, _key, kek_id, wrapped}} <- created do
        %{
          subject_type: type,
          subject_id: id,
          key_version: version,
          kek_id: kek_id,
          wrapped_key: wrapped
        }
      end

    # Not logged: Ecto prints a query's parameters at `:debug`, and a wrapped key in a
    # log file, with the master key, reads the subject after its erasure.
    {inserted, _} =
      if rows == [],
        do: {0, nil},
        else: repo.insert_all(@keys, rows, on_conflict: :nothing, log: false)

    # Another dispatch created one between `prepare/2` and the lock; its key is the
    # one its events are sealed with, so read them all again. Rare, and the only
    # vault call under the lock.
    if inserted < length(rows) do
      store(repo, %{prepare(repo, prepared.subjects) | created: %{}})
    else
      Map.merge(
        existing,
        Map.new(created, fn {subject, {v, key, _, _}} -> {subject, {v, key}} end)
      )
    end
  end

  # Documented on `EhosContract.erase/3`, which delegates here.
  @doc false
  @spec erase(atom(), String.t(), keyword() | map()) ::
          {:ok, :erased | :no_data | :already_erased}
  def erase(subject, id, opts) when is_atom(subject) and is_binary(id) do
    opts = Map.new(opts)

    actor =
      case Map.get(opts, :actor) do
        %Actor{} = actor ->
          actor

        other ->
          raise ArgumentError,
                "erase takes `actor:`, an EhosContract.Actor, and got #{inspect(other)}"
      end

    declared!(subject)
    repo = EhosContract.Config.fetch!(:repo)
    type = Atom.to_string(subject)

    {:ok, found} =
      Runner.transaction(repo, fn ->
        :ok = Store.lock(repo)

        # A subject whose data keys a destroyed master key wraps reads as erased, but
        # its erasure is not recorded yet: this records it and deletes those keys.
        if MapSet.size(recorded_among(repo, [{subject, id}])) == 0 do
          now = Clock.now()

          {deleted, _} =
            repo.delete_all(
              from(k in @keys, where: k.subject_type == ^type and k.subject_id == ^id)
            )

          repo.insert_all(@erasures, [
            %{
              subject_type: type,
              subject_id: id,
              erased_at: now,
              requested_by: Actor.label(actor)
            }
          ])

          {:ok, [row]} =
            Store.append(
              repo,
              [
                %{
                  type: @erased,
                  contract: erased_contract(),
                  contract_version: EhosContract.version(),
                  actor: Actor.label(actor),
                  correlation_id: Ecto.UUID.generate(),
                  occurred_at: now,
                  payload: %{"subject_type" => type, "subject_id" => id},
                  metadata: Map.put(Actor.recorded(actor), "issued_by", Actor.label(actor))
                }
              ],
              :none
            )

          forget_inline!(repo, row, %Erased{subject: subject, id: id})

          if Enum.any?(Implementations.subscribed(), &forgets_after?/1),
            do: Runner.notify_on_commit()

          if deleted > 0, do: :erased, else: :no_data
        else
          :already_erased
        end
      end)

    {:ok, found}
  end

  defp forgets_after?(consumer),
    do: consumer.delivery == :at_least_once and Map.has_key?(consumer.callbacks, @erased)

  # Every read model delivered in the transaction that forgets, as dispatch projects an
  # appended event: a registered one's row advances with it, and one being rebuilt is
  # left to its runner, which reaches the erasure as it catches up (v2 §12). One that
  # failed while it was rebuilt (issue #550) may stay failing for days, so it forgets
  # at once too (issue #557), but its rows are partial: a `forget/2` that raises on
  # them is undone and left to its runner, so that it does not roll the erasure back.
  defp forget_inline!(repo, row, erased) do
    case Implementations.inline(nil, @erased) do
      [] -> :ok
      consumers -> forget_inline!(repo, row, erased, consumers)
    end
  end

  defp forget_inline!(repo, row, erased, consumers) do
    keys = for c <- consumers, do: c.key

    behind =
      repo.all(
        from(s in SubscriptionRecord,
          where: s.name in ^keys and s.status in ^SubscriptionRecord.behind(),
          select: {s.name, s.status}
        )
      )
      |> Map.new()

    for consumer <- consumers do
      case Map.get(behind, consumer.key) do
        nil -> :ok = Consumer.handle!(consumer, erased, [])
        "failing" -> forget_failing(repo, consumer, erased)
        "rebuilding" -> :ok
      end
    end

    repo.update_all(
      from(s in SubscriptionRecord,
        where:
          s.name in ^keys and s.status not in ^SubscriptionRecord.behind() and
            s.position < ^row.position
      ),
      set: [position: row.position, updated_at: DateTime.utc_now()]
    )
  end

  # Ecto's nested transaction takes no savepoint, and a raise in one fails the
  # erasure's, so the savepoint is taken by hand. Rolling back to it also clears an
  # error Postgres raised, but keeps the savepoint, so it is released after: several
  # read models whose forget/2 raised in one erasure leave none open. The row stays
  # failing where it was: its runner takes the erasure again after a skip or a
  # reset, and a second `forget/2` changes nothing.
  defp forget_failing(repo, consumer, erased) do
    repo.query!("SAVEPOINT ehos_contract_forget")

    try do
      Consumer.handle!(consumer, erased, [])
    rescue
      exception ->
        repo.query!("ROLLBACK TO SAVEPOINT ehos_contract_forget")
        repo.query!("RELEASE SAVEPOINT ehos_contract_forget")

        Logger.warning(
          "subscription #{consumer.key}: it is failing, and its forget/2 raised " <>
            "#{inspect(exception.__struct__)} on an erasure of subject type " <>
            "#{erased.subject}, so its rows keep the subject until it is reset, or until " <>
            "it is skipped and its runner's forget/2 succeeds at the erasure"
        )
    else
      :ok -> repo.query!("RELEASE SAVEPOINT ehos_contract_forget")
    end
  end

  defp declared!(subject) do
    declared =
      for contract <- Registry.contracts(),
          domain = EhosContract.Model.fetch(contract).domain,
          Code.ensure_loaded?(domain) and
            function_exported?(domain, :__ehos_contract_model__, 0),
          %{name: name} <- domain.__ehos_contract_model__().subjects,
          uniq: true,
          do: name

    unless subject in declared do
      raise ArgumentError,
            "no domain of the host's contracts declares subject #{inspect(subject)}; " <>
              "they declare #{inspect(Enum.sort(declared))}"
    end
  end

  # The event `erase/3` appended, as a read model's `forget/2` is handed it:
  # `%EhosContract.Erased{}` naming the subject.
  # Called by consumer.ex.
  @doc false
  #
  # A type no domain declares any more has no atom, and no read model holds its data:
  # it stays a string, so a replay goes past the event instead of stopping at it.
  @spec erased_event(map()) :: Erased.t()
  def erased_event(%{"subject_type" => type, "subject_id" => id}) do
    subject =
      try do
        String.to_existing_atom(type)
      rescue
        ArgumentError -> type
      end

    %Erased{subject: subject, id: id}
  end

  # Raises when a read model that projects personal data defines no `forget/2`: it
  # would keep an erased subject's data in the host's tables. Called by the engine's
  # supervisor at boot, on every consumer of the host's contracts.
  @doc false
  @spec check_forgetting!([Implementations.consumer()]) :: :ok
  def check_forgetting!(consumers) do
    missing =
      for %{kind: :read_model, module: module} = consumer <- consumers,
          Map.has_key?(consumer.callbacks, @erased),
          module != nil,
          not (Code.ensure_loaded?(module) and function_exported?(module, :forget, 2)),
          do: consumer

    case missing do
      [] ->
        :ok

      missing ->
        raise ArgumentError,
              "#{Enum.map_join(missing, ", ", &"read model #{inspect(&1.name)} of #{inspect(&1.contract)}")} " <>
                "project personal data and define no forget/2, so an erased subject's data would " <>
                "stay in their tables; define forget(subject_type, subject_id)"
    end
  end

  # Every data key of `subjects`, every version, in one query, except the ones a
  # destroyed master key wraps. A subject without keys is absent: its sealed fields
  # read back as `EhosContract.Erased`.
  # Called by consumer.ex.
  @doc false
  @spec for_reading(module(), [subject()]) :: keys()
  def for_reading(_repo, []), do: %{}

  def for_reading(repo, subjects) do
    {types, ids} = unzip(subjects)
    destroyed = Vault.destroyed()

    repo.all(
      from(k in @keys,
        where:
          fragment(
            "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::text[]))",
            k.subject_type,
            k.subject_id,
            type(^types, {:array, :string}),
            type(^ids, {:array, :string})
          ) and k.kek_id not in ^destroyed,
        select: {k.subject_type, k.subject_id, k.key_version, k.kek_id, k.wrapped_key}
      )
    )
    |> Map.new(fn {type, id, version, kek_id, wrapped} ->
      {{type, id, version}, unwrap!(type, version, kek_id, wrapped, id)}
    end)
  end

  # The subjects among `subjects` that are erased, as `{type, id}` strings: the ones
  # whose missing key means `EhosContract.Erased`. A subject is erased when its erasure
  # is recorded, or when a destroyed master key wraps one of its data keys: that key
  # cannot be read again, and a new key would make new data readable beside data that
  # is lost. No query for no subjects, a second only when a master key is destroyed.
  # Called by consumer.ex.
  @doc false
  @spec erased_among(module(), [subject()]) :: MapSet.t({String.t(), String.t()})
  def erased_among(_repo, []), do: MapSet.new()

  # The data keys are asked before the erasures: an `erase/3` that commits between the
  # two queries deleted the keys and recorded the erasure in one transaction, so the
  # second query sees the erasure. The other order would see neither.
  def erased_among(repo, subjects) do
    lost = lost_among(repo, subjects)
    MapSet.union(lost, recorded_among(repo, subjects))
  end

  defp recorded_among(repo, subjects) do
    {types, ids} = unzip(subjects)

    repo.all(
      from(e in @erasures,
        where:
          fragment(
            "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::text[]))",
            e.subject_type,
            e.subject_id,
            type(^types, {:array, :string}),
            type(^ids, {:array, :string})
          ),
        select: {e.subject_type, e.subject_id}
      )
    )
    |> MapSet.new()
  end

  # The subjects among `subjects` with a data key under a destroyed master key. No
  # query while no master key is destroyed.
  defp lost_among(_repo, []), do: MapSet.new()
  defp lost_among(repo, subjects), do: lost_among(repo, subjects, Vault.destroyed())

  defp lost_among(_repo, _subjects, []), do: MapSet.new()

  defp lost_among(repo, subjects, destroyed) do
    {types, ids} = unzip(subjects)

    repo.all(
      from(k in @keys,
        where:
          fragment(
            "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::text[]))",
            k.subject_type,
            k.subject_id,
            type(^types, {:array, :string}),
            type(^ids, {:array, :string})
          ) and k.kek_id in ^destroyed,
        distinct: true,
        select: {k.subject_type, k.subject_id}
      )
    )
    |> MapSet.new()
  end

  defp unzip(subjects) do
    subjects
    |> Enum.uniq()
    |> Enum.map(fn {t, id} -> {Atom.to_string(t), id} end)
    |> Enum.unzip()
  end

  defp unwrap!(type, version, kek_id, wrapped, id) do
    case Vault.unwrap(kek_id, wrapped, context(type, id, version)) do
      {:ok, key} ->
        key

      :error ->
        raise ArgumentError,
              "a data key of subject type #{inspect(type)} cannot be unwrapped with master key " <>
                "#{inspect(kek_id)}; is that key still in the vault?"
    end
  end

  # The function `EhosContract.Codec.encode/4` seals the personal fields of an event
  # of `type` with, taking each subject's key from `keys`. Called by the dispatcher
  # when it appends.
  @doc false
  @spec sealer(current_keys(), String.t()) :: Codec.seal()
  def sealer(keys, type) do
    # Neither failure may say more than the field: `Map.fetch!/2` would print every
    # key of the dispatch, and `Jason.encode!/1` the value.
    fn path, {subject, id}, value ->
      {version, key} =
        case Map.fetch(keys, {Atom.to_string(subject), id}) do
          {:ok, current} ->
            current

          :error ->
            raise ArgumentError,
                  "field #{path} is personal to subject #{subject} #{inspect(id)}, whose key was " <>
                    "not prepared for this append"
        end

      json =
        case Jason.encode(value) do
          {:ok, json} ->
            json

          {:error, _} ->
            raise ArgumentError,
                  "field #{path} holds a value that cannot be written as JSON, such as text " <>
                    "that is not UTF-8"
        end

      iv = :crypto.strong_rand_bytes(12)
      aad = aad(type, path, subject, id, version)
      {ct, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, json, aad, true)
      %{"$eh" => "enc1", "k" => version, "d" => Base.encode64(iv <> tag <> ct)}
    end
  end

  # The function `EhosContract.Codec.decode/4` opens the sealed fields of an event of
  # `type` with. A subject `keys` has no key for opens as `:erased` when it is among
  # `erased` (`erased_among/2`), and raises otherwise: a key that is gone without an
  # erasure is a key store that is not the log's — a partial restore, another
  # database — and reading on would turn good data into erased data for good. Called
  # by `EhosContract.Consumer` when it decodes a row of the log.
  @doc false
  @spec opener(keys(), String.t(), MapSet.t({String.t(), String.t()})) :: Codec.open()
  def opener(keys, type, erased \\ MapSet.new()) do
    fn
      path, {subject, id}, %{"$eh" => "enc1", "k" => version, "d" => data}
      when is_integer(version) and is_binary(data) ->
        case Map.fetch(keys, {Atom.to_string(subject), id, version}) do
          {:ok, key} -> open(key, data, aad(type, path, subject, id, version))
          :error -> missing(subject, id, version, erased)
        end

      _path, _subject, _other ->
        :error
    end
  end

  defp open(key, data, aad) do
    with {:ok, <<iv::binary-12, tag::binary-16, ct::binary>>} <- Base.decode64(data),
         json when is_binary(json) <-
           :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, ct, aad, tag, false),
         {:ok, value} <- Jason.decode(json) do
      {:ok, value}
    else
      # A ciphertext that does not open, which the codec reports as a field that
      # does not fit.
      _ -> :error
    end
  end

  defp missing(subject, id, version, erased) do
    if MapSet.member?(erased, {Atom.to_string(subject), id}) do
      :erased
    else
      raise ArgumentError,
            "the data key of subject #{subject} #{inspect(id)}, version #{version}, is missing, " <>
              "and the subject was never erased; the key store is not the one this log was " <>
              "written with"
    end
  end

  @doc """
  Rewraps, with the vault's current master key, every data key another master key
  wraps: `mix ehos_contract.rewrap --expect <key id>`. Returns how many it rewrapped.

  `expect` is the id of the master key the rotation moves to. When the vault's
  current key is another one, it raises before it rewraps anything: a run with the
  configuration of before the rotation would move every data key back to the old
  key, which the next deploy removes.

      EhosContract.Personal.rewrap!(MyApp.Repo, "2026-09")

  From a release, call it in a running node, with `rpc`: it needs the repo and the
  master keys.

  Each batch of `batch` keys is one transaction, and skips keys another run holds;
  when any key is left on another master key at the end, it raises, so "done" means
  none is.
  """
  @spec rewrap!(module(), Vault.kek_id(), pos_integer()) :: non_neg_integer()
  def rewrap!(repo, expect, batch \\ 500) when is_binary(expect) do
    current = Vault.current()
    # Their data keys cannot be unwrapped, and are left until `erase/3` deletes them.
    skipped = [current | Vault.destroyed()]

    unless current == expect do
      raise ArgumentError,
            "the vault wraps with #{inspect(current)}, not with #{inspect(expect)} that was " <>
              "expected, so no data key was rewrapped; run the rewrap with the configuration " <>
              "that lists #{inspect(expect)} first, and check that #{inspect(expect)} is the " <>
              "id of the new key"
    end

    count = rewrap!(repo, batch, current, skipped, 0)

    # A batch skips the keys another run holds, so an empty batch does not mean that
    # none is left; the old master key may only go when none is.
    case repo.one(from(k in @keys, where: k.kek_id not in ^skipped, select: count())) do
      0 ->
        count

      left ->
        raise ArgumentError,
              "#{count} data keys rewrapped, and #{left} are still wrapped by another master key " <>
                "than #{inspect(current)} — another rewrap holds them, or wrote them meanwhile; " <>
                "run it again before the old master key leaves the vault"
    end
  end

  defp rewrap!(repo, batch, current, skipped, done) do
    {:ok, count} =
      repo.transaction(fn ->
        rows =
          repo.all(
            from(k in @keys,
              where: k.kek_id not in ^skipped,
              limit: ^batch,
              lock: "FOR UPDATE SKIP LOCKED",
              select: {k.subject_type, k.subject_id, k.key_version, k.kek_id, k.wrapped_key}
            )
          )

        for {type, id, version, kek_id, wrapped} <- rows do
          context = context(type, id, version)
          key = unwrap!(type, version, kek_id, wrapped, id)
          {new_kek, new_wrapped} = Vault.wrap(key, context)

          # A vault that wraps with another key than the one it calls current would
          # have this pass over the same rows for ever.
          unless new_kek == current do
            raise ArgumentError,
                  "the vault wrapped with #{inspect(new_kek)} and calls #{inspect(current)} current"
          end

          repo.update_all(
            from(k in @keys,
              where: k.subject_type == ^type and k.subject_id == ^id and k.key_version == ^version
            ),
            [set: [kek_id: new_kek, wrapped_key: new_wrapped]],
            log: false
          )
        end

        length(rows)
      end)

    if count == 0, do: done, else: rewrap!(repo, batch, current, skipped, done + count)
  end

  # Raises when `models` declare a personal field and a stored data key is wrapped by
  # a master key the vault cannot unwrap with: one removed while it still wraps data
  # keys, or one whose id stayed and whose bytes changed. It unwraps one data key of
  # each master key, so it reads a row for each, not the table. A data key of a master
  # key that `destroyed:` names must not unwrap, and a warning counts them. Called by the
  # engine's supervisor at boot, after `EhosContract.Vault.check!/1`.
  @doc false
  @spec check_master_keys!(module(), [map()]) :: :ok
  def check_master_keys!(repo, models) do
    if Enum.any?(models, &declares?/1), do: check_samples!(repo, @check_rounds)
    :ok
  end

  # A key's data keys are counted apart from the sample, and a rewrap on another node
  # can move the last of them in between. They moved to a master key the samples may
  # not hold, so the samples are taken again, a bounded number of times.
  defp check_samples!(repo, rounds) do
    destroyed = Vault.destroyed()

    checked =
      for [kek_id | _] = sample <- samples(repo) do
        if kek_id in destroyed,
          do: check_destroyed!(sample),
          else: check_master_key!(repo, sample)
      end

    if :moved in checked,
      do: check_again!(repo, rounds - 1),
      else: for({:destroyed, kek_id} <- checked, do: warn_destroyed(repo, kek_id))
  end

  # A key named destroyed that still unwraps is one that is not: its subjects would
  # read as erased, the rewrap would leave them, and an operator who then removes the
  # key from the vault would lose data that was readable.
  defp check_destroyed!([kek_id, type, id, version, wrapped]) do
    case Vault.unwrap(kek_id, wrapped, context(type, id, version)) do
      :error ->
        {:destroyed, kek_id}

      {:ok, _key} ->
        raise ArgumentError,
              "config :ehos_contract, EhosContract.Vault, destroyed: names " <>
                "#{inspect(kek_id)}, and the vault unwraps a data key of it. Name only the " <>
                "master keys that you destroyed"
    end
  end

  defp warn_destroyed(repo, kek_id) do
    count = repo.one(from(k in @keys, where: k.kek_id == ^kek_id, select: count()))

    if count > 0 do
      Logger.warning(
        "#{data_keys(count)} wrapped by master key #{inspect(kek_id)}, which " <>
          "`config :ehos_contract, EhosContract.Vault, destroyed:` names. The engine reads " <>
          "their subjects as erased. Call `EhosContract.erase/3` for each of them to delete " <>
          "those data keys and record the erasure"
      )
    end

    :ok
  end

  defp check_again!(_repo, 0) do
    raise ArgumentError,
          "The data keys moved to another master key while the engine checked them, " <>
            "#{@check_rounds} times. A rewrap is likely running on another node. Start the " <>
            "engine again when the rewrap ends"
  end

  defp check_again!(repo, rounds), do: check_samples!(repo, rounds)

  defp check_master_key!(repo, [kek_id, type, id, version, wrapped]) do
    case Vault.unwrap(kek_id, wrapped, context(type, id, version)) do
      {:ok, _key} ->
        :ok

      :error ->
        repo.one(from(k in @keys, where: k.kek_id == ^kek_id, select: count()))
        |> refuse_master_key!(kek_id)
    end
  end

  defp refuse_master_key!(0, _kek_id), do: :moved

  defp refuse_master_key!(count, kek_id) do
    raise ArgumentError,
          "#{data_keys(count)} wrapped by master key #{inspect(kek_id)}. The vault cannot " <>
            "unwrap the data key that the engine tried, so the engine cannot read the " <>
            "personal data of its subject. " <> remedy(kek_id, Vault.current())
  end

  # The vault wraps with the id it cannot unwrap with, so its bytes under that id are
  # likely not the ones that wrapped the row; a rewrap would move nothing, since it
  # skips the current key's rows. Only one row was tried, so the text asks for the bytes
  # of that row, not of every row under the id: rows wrapped since a change need the new.
  defp remedy(current, current) do
    "The vault wraps with #{inspect(current)}. Check that its bytes are the bytes that " <>
      "wrapped that data key"
  end

  defp remedy(kek_id, current) do
    "Put #{inspect(kek_id)} back in the vault, with the bytes that wrapped its data keys. " <>
      "Then run `mix ehos_contract.rewrap --expect #{inspect(current)}` before you remove it. " <>
      "If you destroyed #{inspect(kek_id)}, it cannot come back: name it in " <>
      "`config :ehos_contract, EhosContract.Vault, destroyed: [...]`, and the engine reads " <>
      "its subjects as erased"
  end

  defp data_keys(1), do: "1 data key is"
  defp data_keys(count), do: "#{count} data keys are"

  # One data key of each master key, as `[kek_id, subject_type, subject_id,
  # key_version, wrapped_key]`. A loose index scan down the `kek_id` index: the row
  # with the smallest id, then the first row whose id is greater than the last. The
  # range and the `ORDER BY` keep each step on the index; an equality on an id with
  # few distinct values lets the planner scan the table for a retired key's last
  # rows. One statement, so one snapshot: a rewrap or an erasure on another node
  # cannot leave an id without its row.
  defp samples(repo) do
    %{rows: rows} =
      repo.query!(
        """
        WITH RECURSIVE k AS (
          (SELECT kek_id, subject_type, subject_id, key_version, wrapped_key
           FROM #{@keys} ORDER BY kek_id LIMIT 1)
          UNION ALL
          SELECT n.* FROM k CROSS JOIN LATERAL (
            SELECT s.kek_id, s.subject_type, s.subject_id, s.key_version, s.wrapped_key
            FROM #{@keys} s WHERE s.kek_id > k.kek_id ORDER BY s.kek_id LIMIT 1
          ) n
        )
        SELECT * FROM k
        """,
        [],
        log: false
      )

    rows
  end

  # What a data key is bound to when wrapped: its row.
  defp context(type, id, version), do: "eh_os_contract.subject_key|#{type}|#{id}|#{version}"

  # What a sealed field is bound to: the event type, the field, the subject, the key.
  defp aad(type, path, subject, id, version), do: "#{type}|#{path}|#{subject}:#{id}|#{version}"
end
