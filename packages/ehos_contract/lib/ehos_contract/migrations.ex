defmodule EhosContract.Migrations do
  # Until 2026-08-21 the tables lived in the host application's
  # `priv/repo/migrations/`, interleaved with the client tree's own, which made the
  # storage the host's to maintain. Before 0.3.0 is released, V01 is rewritten in
  # place (the idempotency index in plan E11f, the append lock's key per schema).
  # Until 2026-09-30 the version was read from and written to `public` by name,
  # whatever the path said, and in any other schema the first `up/0` failed on a
  # `public.ehos_contract_events` that did not exist (issue #51).
  @moduledoc """
  The tables the engine owns, as a migration a consumer calls.

  The storage is the engine's to maintain, not the host's: the schemas are in this
  package, the queries are in this package, and a host that had to keep the tables
  itself would find out from a crash that it fell a column behind. A library that
  owns storage ships the migration for it — the precedent is Oban, and this follows
  its shape deliberately rather than inventing one.

  ## Usage

      mix ecto.gen.migration add_ehos_contract

  and call into here:

      defmodule MyApp.Repo.Migrations.AddEhosContract do
        use Ecto.Migration

        def up, do: EhosContract.Migrations.up()
        def down, do: EhosContract.Migrations.down()
      end

  When a later release raises `current_version/0`, the upgrade is another
  generated migration and not a rewrite of the one above:

      defmodule MyApp.Repo.Migrations.UpgradeEhosContractToV3 do
        use Ecto.Migration

        def up, do: EhosContract.Migrations.up(version: 3)
        def down, do: EhosContract.Migrations.down(version: 3)
      end

  Version 2 adds the column that keeps what a command's decision read
  (`EhosContract.Entities`). Version 3 removes the columns that filed an event and a
  command under the process a contract declared, which a contract no longer can: an
  event's runs are the rows of `EhosContract.EventRun`, filed under the process modules
  that include it. Version 4 records the digest of a contract's words beside its
  version on each deployment (`EhosContract.Deployment`), so a change of the words
  alone is a deployment of its own. Version 5 keeps the status a failing subscription
  failed in, so that skipping the event goes back to it: a rebuild goes on rebuilding.
  Version 6 adds a trigger that wakes the subscription runners when a transaction that
  appended to the log commits, also a transaction of the host's own code. Version 7
  renames the storage from `eh_os_contract_*`, the library's name until 0.11, to
  `ehos_contract_*`, with the rows the engine wrote under the old name: the two event
  types of its own, and Oban's jobs of its workers. Version 8 records, on each
  command's row, through which client a credential's actor issued it and who acted
  for its subject (`EhosContract.Actor`); rows written before it have neither. Version 9
  adds what the record of changes of a read model that leaves to EHOS's reader needs:
  the keys of the rows that left a table, and the trigger functions that
  `record_changes/2` attaches to it (see "A read model that leaves" below). This release
  starts on version 8 too, while no contract marks a read model with `ei:`.

  **A version that removes a column stops the release before it.** A node of the
  older release would write the removed columns on every append. So each version
  records, beside itself, the oldest version of the engine that runs on it: a version
  that only adds keeps the one of the version before it, and a version that removes
  or renames records itself. The engine refuses to start on storage whose oldest
  version is newer than its own, and a deploy that migrates to such a version stops
  the nodes of the old release first. Version 8 only adds, so a release of version 8
  or later starts on storage that a newer release only added to. A release before
  version 8 does not read this, and refuses any newer storage.

  **The mechanism exists at version 1, when there is nothing to upgrade from.**
  That is the point of building it now: the first schema change is the moment it
  is too late to add, because by then every consumer is already on an unversioned
  create and there is no recorded state to migrate from.

  ## A read model that leaves

  A read model leaves to EHOS's reader when its contract marks it with `ei:`. So that the
  reader can take only the rows of a view that changed since its last read, the table of
  each such read model keeps a record of changes: the date of
  each row's last change, and the key of each row that left the table. The database
  writes both, with triggers, so no projection writes a date, and a change made by hand
  in SQL is dated too. Add the record in a migration of the host's own, after the
  migration that creates the table and the one that raises the storage to version 9:

      defmodule MyApp.Repo.Migrations.RecordChangesLoans do
        use Ecto.Migration

        def change, do: EhosContract.Migrations.record_changes(:loans, key: [:loan_id])
      end

  `mix ehos_contract.gen.migration` writes this call into the migration of a new table,
  and `--all` writes one such migration for each table that exists without it.
  `EhosContract.Testing.assert_read_model_tables/1` fails for a read model that leaves
  and has no record. See `record_changes/2`, and `unrecord_changes/2` for a read model
  whose mark a team takes away.

  ## Oban's tables are not ours

  The engine runs effects and timers through Oban, so a consumer needs
  Oban's tables too. Those are Oban's to create, and `up/1` deliberately does not
  wrap `Oban.Migration.up/1`: wrapping it would tie the engine's version to
  Oban's, hide an upgrade the consumer must decide about, and break the moment a
  consumer already runs Oban for its own work. Call it yourself, alongside this:

      def up do
        Oban.Migration.up()
        EhosContract.Migrations.up()
      end

  ## Where the version is recorded

  In a comment on `ehos_contract_events`, read back by `migrated_version/0`. This is Oban's
  trick and it is used here for Oban's reason: `up/1` has to know what the
  database already has, and the alternative — a table of our own to hold one
  integer — is a second thing to migrate before you can migrate anything.

  ## In a schema other than `public`

  Nothing here names a schema. The tables, the functions and the triggers are
  created unqualified, so they land in `current_schema()`, the first schema of the
  connection's `search_path`; the version is read there and written with an
  unqualified `COMMENT ON TABLE`; and every query at run time is unqualified too. So
  an application whose tables live in their own schema sets it on the repo, and
  gives Oban the same schema as its prefix, without creating it:

      config :my_app, MyApp.Repo, parameters: [search_path: "ledger_production"]

      def up do
        Oban.Migration.up(prefix: "ledger_production", create_schema: false)
        EhosContract.Migrations.up()
      end

  Oban's prefix is also where the log's trigger sends its wake: on the channel of the
  log's schema, to Oban's Postgres notifier. With another prefix or another notifier,
  an append in a transaction of the host's own code waits for the runners' poll, every
  30 seconds unless `EhosContract`'s `subscription_poll:` says otherwise.

  The schema has to exist before the migrations run, as EHOS creates it: Ecto reads
  and writes its own `schema_migrations` through the same path before any migration
  runs, so a schema created by one of them leaves that table in the next one.

  The role that migrates needs to create in that schema and nowhere else. The role
  the application runs as needs `SELECT`, `INSERT`, `UPDATE` and `DELETE` on the
  tables, `USAGE` on the sequences, and `EXECUTE` on the engine's four functions,
  which PostgreSQL grants to `PUBLIC` unless the database revokes it: nothing at run
  time creates, alters or drops anything. Oban's tables go where its `prefix:` says,
  and the engine reads them there.

  **Ecto's migration prefix is not supported** (`mix ecto.migrate --prefix`,
  `:migration_default_prefix`): `create table` would follow it while the functions,
  the triggers and the version follow the `search_path`. Set the path instead.
  """

  use Ecto.Migration

  require Logger

  alias EhosContract.EiExport.Fields

  @initial_version 1
  @current_version 9

  # The version that keeps the record of changes, which only the export of a marked read
  # model uses, and the one that an application without such a read model runs on (#808).
  @export 9
  @without_export 8

  # The oldest version of the engine that runs on storage at each version, where it is
  # not that version itself: a version that only adds nullable columns keeps the one
  # of the version before it (#770). Recorded beside the version, since an older
  # release cannot know what a newer version did.
  @oldest_runs_on %{8 => 7, 9 => 7}

  # Since version 8, on `ehos_contract_commands`, in `current_schema()` as the version.
  # Read with the version again, in one statement and so one snapshot: a rollback that
  # commits between two reads would pair the newer version with an older floor.
  @oldest_query """
  SELECT
    (SELECT pg_catalog.obj_description(pg_class.oid, 'pg_class')
     FROM pg_class
     JOIN pg_namespace ON pg_namespace.oid = pg_class.relnamespace
     WHERE pg_class.relname = 'ehos_contract_commands'
     AND pg_namespace.nspname = current_schema()),
    (SELECT pg_catalog.obj_description(pg_class.oid, 'pg_class')
     FROM pg_class
     JOIN pg_namespace ON pg_namespace.oid = pg_class.relnamespace
     WHERE pg_class.relname = 'ehos_contract_events'
     AND pg_namespace.nspname = current_schema())
  """

  # Under either name: versions 1 to 6 are recorded on `eh_os_contract_events`, the
  # table's name until version 7 renames it (#428), and the comment moves with it.
  # In `current_schema()`, where `CREATE TABLE` puts the tables, and not the first
  # match on the path: with `search_path: "ledger, public"` and the tables already
  # in `public`, that match would be theirs. With the table's name, which a refusal of
  # its comment gives.
  @version_query """
  SELECT pg_class.relname, pg_catalog.obj_description(pg_class.oid, 'pg_class')
  FROM pg_class
  JOIN pg_namespace ON pg_namespace.oid = pg_class.relnamespace
  WHERE pg_class.relname IN ('ehos_contract_events', 'eh_os_contract_events')
  AND pg_namespace.nspname = current_schema()
  """

  # Storage migrated before 0.3.0 recorded versions 3 to 5 with another meaning, and
  # this release's version 3 is the first to have no `instance_id` on the events table
  # (plan DD, P2h, #221). A database recording 3 or more with the column is one of those.
  @pre_release_query """
  SELECT 1 FROM information_schema.columns
  WHERE table_schema = current_schema()
  AND table_name IN ('ehos_contract_events', 'eh_os_contract_events')
  AND column_name = 'instance_id'
  """

  @pre_release_message "it was migrated before 0.3.0, whose versions 3–5 are gone, and it " <>
                         "cannot be upgraded, since 0.3.0 starts again from version 1: drop " <>
                         "the database and create it again, or keep it on 0.2"

  # How long the boot waits on each of its queries before it fails, instead of the
  # repo's `timeout:`, by default 15 seconds: a database that does not answer stops the boot, saying so (#774).
  @check_options [log: false, timeout: 5_000]

  @doc "The oldest version this module can create."
  @spec initial_version() :: pos_integer()
  def initial_version, do: @initial_version

  @doc "The version `up/1` migrates to when no version is given."
  @spec current_version() :: pos_integer()
  def current_version, do: @current_version

  @doc """
  Runs every version between what the database has and `:version`.

  Defaults to `current_version/0`. Idempotent: a database already at the target,
  or beyond it within the versions this release knows, is left alone, so re-running
  a consumer's migration is safe.

  Raises on a target this release does not have, on a database that records a
  version it does not know, one migrated by a newer release, and on a version comment
  that is not a version. Left alone, such a
  database would pass as current, and a later version of this module would skip what
  it adds.
  """
  @spec up(keyword()) :: :ok
  def up(opts \\ []) when is_list(opts) do
    target = target!(Keyword.get(opts, :version, @current_version))
    # What the host queued before this call has to have run before anything is read:
    # a `CREATE SCHEMA` or `SET search_path` changes which schema the version, the
    # tables and the append lock's key belong to.
    flush()
    recorded = known!(migrated_version(), repo())

    cond do
      recorded == 0 -> change(@initial_version..target, :up)
      recorded < target -> change((recorded + 1)..target, :up)
      true -> :ok
    end
  end

  @doc """
  Adds the record of changes to `table`, the table of a read model that leaves to
  EHOS's reader, in a migration of the host's own. `key:` is the read model's key, in
  its order. Reversible inside `change/0`, for the first call on a table.

      def change, do: EhosContract.Migrations.record_changes(:loans, key: [:loan_id])

  It adds these to the table:

  - a column `ehos_changed_at`, `timestamptz NOT NULL`. A trigger sets it to the time of
    each insert and update. The rows that the table already holds get the time of the
    migration, and PostgreSQL adds the column without a rewrite of the table;
  - a trigger that keeps the key of each deleted row, and of each row whose key an update
    changes, in `ehos_contract_removed_keys`, with the time it left;
  - a trigger on `TRUNCATE`, which starts the record again;
  - the table's row in `ehos_contract_view_records`, whose record begins now. EHOS's
    reader reads the view whole before it can read what changed.

  The table and the storage at version 9 must exist before it runs. The read model's
  projection writes no date, and needs no change. A field named `ehos_changed_at` cannot
  be recorded.

  When the read model's key changes, call it again: it replaces the triggers, and the
  record begins again. Call it after the columns of the new key exist, and before a
  column of the old key is dropped or changed: a trigger depends on those columns.
  Record the new key in `up/0` and the old key in `down/0`, because a rollback of
  `change/0` removes the record:

      def up, do: EhosContract.Migrations.record_changes(:loans, key: [:loan_id, :line])
      def down, do: EhosContract.Migrations.record_changes(:loans, key: [:loan_id])

  Keep the migration's transaction, as a migration does by default. Without it, a
  statement that fails can leave the table with no triggers.
  """
  @spec record_changes(atom() | String.t(), keyword()) :: :ok
  def record_changes(table, opts) when (is_atom(table) or is_binary(table)) and is_list(opts) do
    {record, unrecord} = recording(table, opts)
    execute(fn -> run(record) end, fn -> run(unrecord) end)
  end

  @doc """
  Takes the record of changes away from `table`, in a migration of the host's own: what
  `record_changes/2` added, with the keys of the rows that left. Reversible inside
  `change/0`: a rollback records the table again, from its own time on.

      def change, do: EhosContract.Migrations.unrecord_changes(:loans, key: [:loan_id])

  Call it when a contract no longer marks the read model with `ei:`. The view stops
  leaving with the release that takes the mark away, and nothing asks for this
  migration. Without it, the triggers stay: each write to the table still runs them, and
  the key of each row that leaves stays in `ehos_contract_removed_keys`, since no read
  deletes the old ones any more. Such a key can be the id of a person, whom an erasure
  does not reach there. Run it with that release or a later one: the release before it
  still answers EHOS's reader, and without the record a read by changes answers
  `409 unknown_since`. It waits for the transactions that use the table, and locks the
  table until the migration ends. Call it before a migration that drops the table: the
  keys do not go with the table, and this call needs it.
  """
  @spec unrecord_changes(atom() | String.t(), keyword()) :: :ok
  def unrecord_changes(table, opts)
      when (is_atom(table) or is_binary(table)) and is_list(opts) do
    {record, unrecord} = recording(table, opts)
    execute(fn -> run(unrecord) end, fn -> run(record) end)
  end

  defp recording(table, opts),
    do: EhosContract.ReadModelTable.recording(to_string(table), Keyword.fetch!(opts, :key))

  # One statement at a time: Postgres prepares each, and refuses two in one.
  defp run(statements) do
    version = migrated_version()

    if version < @export do
      raise ArgumentError,
            "the record of changes needs ehos_contract storage at version #{@export}, and it " <>
              "is at version #{version}: call EhosContract.Migrations.up(version: #{@export}) " <>
              "in a migration before this one"
    end

    Enum.each(statements, &repo().query!(&1, [], log: false))
  end

  @doc """
  Rolls back from what the database has down to and including `:version`.

  Defaults to `initial_version/0`, which drops the engine's storage entirely. Raises
  where `up/1` does. A schema with no version
  recorded is left alone: the unqualified drops would otherwise find the tables of
  the next schema on the `search_path`.
  """
  @spec down(keyword()) :: :ok
  def down(opts \\ []) when is_list(opts) do
    target = target!(Keyword.get(opts, :version, @initial_version))
    flush()
    recorded = known!(migrated_version(), repo())

    if recorded >= target, do: change(recorded..target//-1, :down), else: :ok
  end

  @doc """
  The version the database is at, or `0` when the engine's storage is absent.

  Reading it costs a query rather than a guess on purpose: "the table exists, so
  it must be current" is the assumption that makes the second version unshippable.
  Raises `ArgumentError` when the table's comment, where the version is recorded, is
  not a version: a host or a tool wrote its own there.
  """
  @spec migrated_version() :: non_neg_integer()
  def migrated_version, do: recorded(repo())

  # Refuses to start the engine on a database whose storage is below the version that
  # `models`, the contracts it runs, need: every command's row would fail on a column this
  # release writes and the database lacks (plan DD, T2a, #240). That is version 8, and 9
  # where a contract marks a read model for EHOS's reader, whose record of changes is all
  # that version 9 adds (#808). Above `current_version/0` too, since
  # version 3 (plan DD, P2h, #221): a newer version may remove a column this release
  # writes, as V03 removes `process` and `instance_id`, and every append would fail.
  # Until V03 every version only added, and a node of the older release ran on newer
  # storage. Since V08 a version records the oldest release that runs on it, and newer
  # storage that records this release or an older one starts it, with a warning
  # (#770). Called when the engine starts, with the host's repo, outside any
  # migration. Raises `ArgumentError` naming both versions and what to do, and a
  # database it cannot ask, or that does not answer within `@check_options`' timeout,
  # raises as itself, never as missing storage.
  @doc false
  @spec check!(module(), [map()]) :: :ok
  def check!(repo, models) do
    {needed, why} = needed(models)

    case repo |> recorded!() |> pre_release!(repo, @check_options) do
      0 ->
        raise ArgumentError,
              "the database has no ehos_contract storage in its current schema: add a " <>
                "migration calling EhosContract.Migrations.up() and run it"

      recorded when recorded < needed ->
        raise ArgumentError,
              "the database's ehos_contract storage is at version #{recorded}, and this " <>
                "release needs version #{needed}#{why}: add a migration calling " <>
                "EhosContract.Migrations.up(version: #{needed}) and run it"

      recorded when recorded > @current_version ->
        newer!(repo, recorded)

      _enough ->
        :ok
    end
  end

  defp needed(models) do
    marked = for m <- models, r <- m.read_models, Fields.marked?(r), do: {m, r}

    case marked do
      [] ->
        {@without_export, ""}

      [{model, read_model} | _] ->
        {@export,
         ", since read model #{inspect(read_model.name)} of #{inspect(model.module)} is " <>
           "marked for EHOS's reader"}
    end
  end

  # Storage a newer release migrated: this release runs on it when that version
  # records this one or an older as the oldest that runs on it (#770).
  defp newer!(repo, recorded) do
    case oldest!(repo, recorded) do
      oldest when oldest <= @current_version ->
        Logger.warning(
          "the database's ehos_contract storage is at version #{recorded}, newer than " <>
            "version #{@current_version}, which this release knows; it records that " <>
            "version #{oldest} and later run on it, so this release starts"
        )

      _newer ->
        raise ArgumentError,
              "the database's ehos_contract storage is at version #{recorded}, newer than " <>
                "version #{@current_version}, which this release of ehos_contract knows: " <>
                "a newer release migrated it, and this one may write what that version " <>
                "removed. Run the release that migrated it, or roll the storage back with " <>
                "EhosContract.Migrations.down(version: #{@current_version + 1}) from that " <>
                "release"
    end
  end

  # The oldest version that runs on the storage, as its version records it; storage of
  # a version that recorded none, before version 8, is its own. So is a comment that
  # is not a version, which a host may have put on the table: refused, never trusted.
  # So is a floor read beside another version than `recorded`: storage migrated while
  # the engine starts.
  defp oldest!(repo, recorded) do
    version = Integer.to_string(recorded)

    with %{rows: [[comment, ^version]]} when is_binary(comment) <-
           repo.query!(@oldest_query, [], @check_options),
         {oldest, ""} when oldest >= @initial_version <- Integer.parse(comment) do
      oldest
    else
      _none -> recorded
    end
  end

  defp recorded(repo) do
    case repo.query(@version_query, [], log: false) do
      {:ok, %{rows: [[table, comment]]}} when is_binary(comment) -> version!(table, comment)
      _ -> 0
    end
  end

  # As `recorded/1`, but an error of the database is raised: at boot, a refused
  # connection read as "no storage" would send the operator to run a migration that ran.
  defp recorded!(repo) do
    case repo.query!(@version_query, [], @check_options) do
      %{rows: [[table, comment]]} when is_binary(comment) -> version!(table, comment)
      _no_table_or_no_comment -> 0
    end
  end

  # The comment of the table the version is recorded on, which a host or a data-catalog
  # tool may have overwritten with a description of its own (#774).
  defp version!(table, comment) do
    case Integer.parse(comment) do
      {version, ""} when version >= @initial_version ->
        version

      _not_a_version ->
        raise ArgumentError,
              "the comment on table #{table} is #{inspect(comment)}, which is not a " <>
                "version: ehos_contract records the version of its storage there. Put " <>
                "back the version the storage is at, with COMMENT ON TABLE #{table} IS " <>
                "'<version>'"
    end
  end

  defp known!(recorded, repo) do
    case pre_release!(recorded, repo) do
      newer when newer > @current_version ->
        raise ArgumentError,
              "ehos_contract_events records version #{newer}, and this release of " <>
                "ehos_contract knows versions up to #{@current_version}: a newer release " <>
                "migrated it, so use that release, or roll the storage back with it."

      known ->
        known
    end
  end

  defp pre_release!(recorded, repo, opts \\ [log: false])

  defp pre_release!(recorded, repo, opts) when recorded >= 3 do
    if match?(%{rows: [_ | _]}, repo.query!(@pre_release_query, [], opts)) do
      raise ArgumentError,
            "ehos_contract_events records version #{recorded}, and " <> @pre_release_message
    end

    recorded
  end

  defp pre_release!(recorded, _repo, _opts), do: recorded

  defp target!(version) when version in @initial_version..@current_version//1, do: version

  # Above the versions it has, a migration of a newer release; anything else, a mistake.
  defp target!(version) when is_integer(version) and version > @current_version do
    raise ArgumentError,
          unknown_target(version) <> ": a migration calling it is of a newer release."
  end

  defp target!(version) do
    raise ArgumentError,
          unknown_target(version) <> ": correct the version the migration calls."
  end

  defp unknown_target(version) do
    "ehos_contract has migration versions #{@initial_version} to #{@current_version}, " <>
      "and #{inspect(version)} is not one of them"
  end

  defp change(range, direction) do
    for index <- range do
      [__MODULE__, "V" <> String.pad_leading(to_string(index), 2, "0")]
      |> Module.concat()
      |> apply(direction, [])
    end

    case direction do
      :up -> record_version(Enum.max(range))
      :down -> record_version(Enum.min(range) - 1)
    end
  end

  # Version 0 is the absence of the tables, and the comment goes with them.
  defp record_version(0), do: :ok

  defp record_version(version) when version < 7 do
    execute("COMMENT ON TABLE eh_os_contract_events IS '#{version}'")
  end

  # The oldest release first: a migration run outside a transaction and stopped
  # between the two leaves the version before, which an older release reads as its
  # own and never reads the oldest of.
  defp record_version(version) do
    oldest = Map.get(@oldest_runs_on, version, version)
    execute("COMMENT ON TABLE ehos_contract_commands IS '#{oldest}'")
    execute("COMMENT ON TABLE ehos_contract_events IS '#{version}'")
  end

  # A `DO` block renaming every constraint, index, trigger, function, table, sequence
  # and view of `current_schema()` whose name starts with `from`, but not with
  # `except` when one is given, to start with `to` instead. Read from the catalog when the block runs, so
  # that it finds what earlier statements of the same migration created. Constraints
  # go first, as renaming one renames the index behind it; tables last, while the
  # triggers' `ON` still names them. Used by V07 and by the credential package's V04.
  @doc false
  @spec rename_prefix(String.t(), String.t(), String.t() | nil) :: String.t()
  def rename_prefix(from, to, except \\ nil) do
    matches = fn
      column when except == nil ->
        "pg_catalog.starts_with(#{column}, '#{from}')"

      column ->
        "pg_catalog.starts_with(#{column}, '#{from}') AND " <>
          "NOT pg_catalog.starts_with(#{column}, '#{except}')"
    end

    renamed = fn column ->
      "'#{to}' || pg_catalog.substr(#{column}, #{String.length(from) + 1})"
    end

    """
    DO $$ DECLARE r record; BEGIN
      FOR r IN SELECT c.conname, c.conrelid::regclass AS rel FROM pg_catalog.pg_constraint c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.connamespace
        WHERE n.nspname = current_schema() AND #{matches.("c.conname")} LOOP
        EXECUTE pg_catalog.format('ALTER TABLE %s RENAME CONSTRAINT %I TO %I',
          r.rel, r.conname, #{renamed.("r.conname")});
      END LOOP;
      FOR r IN SELECT c.relname FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = current_schema() AND c.relkind IN ('i', 'I')
          AND #{matches.("c.relname")} LOOP
        EXECUTE pg_catalog.format('ALTER INDEX %I RENAME TO %I', r.relname, #{renamed.("r.relname")});
      END LOOP;
      FOR r IN SELECT t.tgname, t.tgrelid::regclass AS rel FROM pg_catalog.pg_trigger t
        JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = current_schema() AND NOT t.tgisinternal
          AND #{matches.("t.tgname")} LOOP
        EXECUTE pg_catalog.format('ALTER TRIGGER %I ON %s RENAME TO %I',
          r.tgname, r.rel, #{renamed.("r.tgname")});
      END LOOP;
      FOR r IN SELECT p.oid::regprocedure AS fn, p.proname FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = current_schema() AND #{matches.("p.proname")} LOOP
        EXECUTE pg_catalog.format('ALTER FUNCTION %s RENAME TO %I', r.fn, #{renamed.("r.proname")});
      END LOOP;
      FOR r IN SELECT c.relname, c.relkind FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = current_schema() AND c.relkind IN ('r', 'p', 'S', 'v', 'm')
          AND #{matches.("c.relname")} LOOP
        EXECUTE pg_catalog.format('ALTER %s %I RENAME TO %I',
          CASE r.relkind WHEN 'S' THEN 'SEQUENCE' WHEN 'v' THEN 'VIEW'
            WHEN 'm' THEN 'MATERIALIZED VIEW' ELSE 'TABLE' END,
          r.relname, #{renamed.("r.relname")});
      END LOOP;
    END $$
    """
  end
end
