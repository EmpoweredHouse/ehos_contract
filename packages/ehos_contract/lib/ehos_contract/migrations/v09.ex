defmodule EhosContract.Migrations.V09 do
  @moduledoc false

  # The record of changes of a read model that leaves to EHOS's reader (C10, after #808):
  # the date of each row's last change, in a column of the read model's own table, and
  # the key of each row that left it. This version adds what every such table shares:
  # the keys that left, one row per table with the earliest date its record can answer
  # and the latest it gave out, and the trigger functions. `record_changes/2` of
  # `EhosContract.Migrations` attaches them to one table, in the host's own migration.
  #
  # The date is `clock_timestamp()`, the time of the write, and not `now()`, the time the
  # transaction began: a writer holds `ROW EXCLUSIVE` on the table from its first write
  # to its commit, so a reader that finds no such lock after it read the clock knows
  # that every write dated before that has committed. A transaction that began earlier
  # and writes later has a later date.
  #
  # The functions that name a table keep the path they were created on, so a write by
  # hand under another `search_path` finds the engine's tables. Only adds: a release of
  # version 8 runs on it.

  use Ecto.Migration

  @doc false
  @spec up() :: :ok
  def up do
    execute("""
    CREATE TABLE ehos_contract_view_records (
      view_table text PRIMARY KEY,
      begins_at timestamptz NOT NULL,
      last_read_at timestamptz
    )
    """)

    execute("""
    CREATE TABLE ehos_contract_removed_keys (
      view_table text NOT NULL,
      key jsonb NOT NULL,
      removed_at timestamptz NOT NULL,
      PRIMARY KEY (view_table, key)
    )
    """)

    create index(:ehos_contract_removed_keys, [:view_table, :removed_at])

    execute("""
    CREATE FUNCTION ehos_contract_view_changed() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      NEW.ehos_changed_at := pg_catalog.clock_timestamp();
      RETURN NEW;
    END $$
    """)

    # Its arguments: the table, then the key's columns. The key is kept as an object of
    # those columns, which the export turns back into the columns' types. `to_jsonb`
    # writes a `timestamptz` in the session's time zone, so the function writes in UTC:
    # one key that left twice, from sessions in two zones, is one row.
    execute("""
    CREATE FUNCTION ehos_contract_view_removed() RETURNS trigger LANGUAGE plpgsql
    SET search_path FROM CURRENT SET timezone TO 'UTC' AS $$
    DECLARE
      old_row jsonb := pg_catalog.to_jsonb(OLD);
      old_key jsonb := '{}';
    BEGIN
      FOR i IN 1 .. TG_NARGS - 1 LOOP
        old_key := old_key || pg_catalog.jsonb_build_object(TG_ARGV[i], old_row -> TG_ARGV[i]);
      END LOOP;

      INSERT INTO ehos_contract_removed_keys (view_table, key, removed_at)
      VALUES (TG_ARGV[0], old_key, pg_catalog.clock_timestamp())
      ON CONFLICT (view_table, key) DO UPDATE SET removed_at = EXCLUDED.removed_at;

      RETURN NULL;
    END $$
    """)

    # The record starts again: it cannot say what changed before now, and the keys it
    # kept are of no use to a reader that reads the view whole.
    execute("""
    CREATE FUNCTION ehos_contract_view_restart(view_name text) RETURNS void LANGUAGE sql
    SET search_path FROM CURRENT AS $$
      UPDATE ehos_contract_view_records SET begins_at = pg_catalog.clock_timestamp()
      WHERE view_table = view_name;
      DELETE FROM ehos_contract_removed_keys WHERE view_table = view_name;
    $$
    """)

    execute("""
    CREATE FUNCTION ehos_contract_view_truncated() RETURNS trigger LANGUAGE plpgsql
    SET search_path FROM CURRENT AS $$
    BEGIN
      PERFORM ehos_contract_view_restart(TG_ARGV[0]);
      RETURN NULL;
    END $$
    """)

    :ok
  end

  @doc false
  @spec down() :: :ok
  def down do
    execute("DROP FUNCTION ehos_contract_view_truncated()")
    execute("DROP FUNCTION ehos_contract_view_restart(text)")
    execute("DROP FUNCTION ehos_contract_view_removed()")
    execute("DROP FUNCTION ehos_contract_view_changed()")
    execute("DROP TABLE ehos_contract_removed_keys")
    execute("DROP TABLE ehos_contract_view_records")
    :ok
  end
end
