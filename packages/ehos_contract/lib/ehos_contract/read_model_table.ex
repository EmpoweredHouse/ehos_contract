defmodule EhosContract.ReadModelTable do
  # #493: the table a read model with `table:` needs, read from its `Row`, for the
  # migration `mix ehos_contract.gen.migration` writes and for the comparison
  # `EhosContract.Testing.assert_read_model_tables/1` makes with the database. One
  # place says what each field's column is, so the two cannot disagree.
  @moduledoc false

  alias EhosContract.EiExport.Fields
  alias EhosContract.Model

  # The triggers of a table's record of changes, each with the function it calls.
  @triggers [
    {"ehos_contract_changed", "ehos_contract_view_changed"},
    {"ehos_contract_removed", "ehos_contract_view_removed"},
    {"ehos_contract_key_changed", "ehos_contract_view_removed"},
    {"ehos_contract_truncated", "ehos_contract_view_truncated"}
  ]

  @typedoc "A column a field needs: its name, the type it stores, and its constraints."
  @type column :: %{
          name: atom(),
          type: term(),
          null: boolean(),
          primary_key: boolean()
        }

  @typedoc "The table a read model with `table:` needs."
  @type t :: %{
          contract: module(),
          read_model: atom(),
          table: String.t(),
          row: module(),
          columns: [column()],
          indexes: [[atom()]],
          key: [atom()],
          leaves: boolean()
        }

  @doc """
  Every read model of `contracts` that names a table, as the table it needs, in the
  order the contracts and their read models are declared. `leaves` says whether EHOS's
  reader takes it, as the export serves it among `contracts`: such a table also keeps
  a record of changes.
  """
  @spec of([module()]) :: [t()]
  def of(contracts) do
    models = Enum.map(contracts, &Model.fetch/1)

    for {contract, model} <- Enum.zip(contracts, models),
        read_model <- model.read_models,
        table = Map.get(read_model, :table),
        table != nil,
        do: table(contract, model, read_model, table, models)
  end

  defp leaves?(model, read_model, models) do
    siblings = Enum.filter(models, &(&1.domain == model.domain))
    scope = Fields.scope(Model.fetch(model.domain), siblings)
    Fields.served(Fields.view(model, read_model, scope), models).exportable
  end

  defp table(contract, model, read_model, table, models) do
    row = Module.concat(Model.module_for(model, :read_model, read_model.name), Row)
    key = Map.get(read_model, :key, [])

    columns =
      for field <- read_model.fields do
        %{
          name: field.name,
          type: row |> apply(:__schema__, [:type, field.name]) |> Ecto.Type.type(),
          # A personal field is blanked when its subject is erased, so its column takes
          # `NULL` whether the field is optional or not.
          null: field.optional or Map.get(field, :personal) != nil,
          primary_key: field.name in key
        }
      end

    %{
      contract: contract,
      read_model: read_model.name,
      table: table,
      row: row,
      columns: columns,
      indexes: indexes(model, read_model, key),
      key: key,
      leaves: leaves?(model, read_model, models)
    }
  end

  # What a row is looked up by besides its key: a subject's field, which `forget/2`
  # deletes or blanks by, and a query's scope, which every scoped answer filters by.
  defp indexes(model, read_model, key) do
    subjects = for f <- read_model.fields, Map.get(f, :subject), do: f.name

    scopes =
      for q <- model.queries,
          q.reads == read_model.name,
          q.scope != nil,
          Enum.any?(read_model.fields, &(&1.name == q.scope)),
          do: q.scope

    (subjects ++ scopes)
    |> Enum.uniq()
    |> Enum.reject(&(key == [&1] or List.first(key) == &1))
    |> Enum.map(&[&1])
  end

  @doc """
  The source of an Ecto migration that creates `table`, as a module named `module`:
  one `add` per field, of the column type its field is stored as, `primary_key: true`
  on the key's fields, `null: false` where the column takes no `NULL`, then an index
  on each field a row is looked up by besides its key.
  """
  @spec migration(t(), module()) :: String.t()
  def migration(table, module) do
    adds =
      for c <- table.columns do
        options =
          Enum.concat([
            if(c.primary_key, do: ["primary_key: true"], else: []),
            if(c.null or c.primary_key, do: [], else: ["null: false"])
          ])

        Enum.join(["      add #{inspect(c.name)}", inspect(column_type(c.type)) | options], ", ")
      end

    indexes =
      for fields <- table.indexes,
          do: "    create index(#{inspect(String.to_atom(table.table))}, #{inspect(fields)})"

    record = if table.leaves, do: ["    " <> record_call(table)], else: []

    """
    defmodule #{inspect(module)} do
      @moduledoc \"\"\"
      The table of read model `#{inspect(table.read_model)}` of `#{inspect(table.contract)}`,
      generated from its declaration by `mix ehos_contract.gen.migration`. Edit it as any
      migration; `EhosContract.Testing.assert_read_model_tables/1` holds the table to the
      contract from here on.
      \"\"\"

      use Ecto.Migration

      def change do
        create table(#{inspect(String.to_atom(table.table))}, primary_key: false) do
    #{Enum.join(adds, "\n")}
        end
    #{if indexes ++ record == [], do: "", else: "\n" <> Enum.join(indexes ++ record, "\n") <> "\n"}  end
    end
    """
  end

  defp record_call(table),
    do:
      "EhosContract.Migrations.record_changes(#{inspect(String.to_atom(table.table))}, " <>
        "key: #{inspect(table.key)})"

  @doc """
  The source of an Ecto migration, a module named `module`, that adds the record of
  changes to `table`, a table that exists: one call to
  `EhosContract.Migrations.record_changes/2`.
  """
  @spec record_migration(t(), module()) :: String.t()
  def record_migration(table, module) do
    """
    defmodule #{inspect(module)} do
      @moduledoc \"\"\"
      The record of changes of read model `#{inspect(table.read_model)}` of
      `#{inspect(table.contract)}`, which leaves to EHOS's reader, generated by
      `mix ehos_contract.gen.migration`.
      \"\"\"

      use Ecto.Migration

      def change, do: #{record_call(table)}
    end
    """
  end

  @doc """
  The statements that add the record of changes to the table `name`, keyed by `key`,
  and the statements that remove it again, as `EhosContract.Migrations.record_changes/2`
  runs them up and down. The names are quoted as Ecto quotes them.
  """
  @spec recording(String.t(), [atom()]) :: {[String.t()], [String.t()]}
  def recording(name, key) do
    table = identifier(name)
    arguments = Enum.map_join([name | Enum.map(key, &Atom.to_string/1)], ", ", &literal/1)
    olds = Enum.map_join(key, ", ", &"OLD.#{identifier(Atom.to_string(&1))}")
    news = Enum.map_join(key, ", ", &"NEW.#{identifier(Atom.to_string(&1))}")

    # The statements run again on a recorded table, as when the read model's key changes:
    # the column is added only where the record's trigger is not there yet, so that a
    # column of the same name that the record did not add still fails, and each trigger
    # is dropped before it is created.
    dropped = for {trigger, _} <- @triggers, do: "DROP TRIGGER IF EXISTS #{trigger} ON #{table}"

    record =
      [
        "DO $$ BEGIN IF NOT EXISTS (SELECT FROM pg_catalog.pg_trigger " <>
          "WHERE tgrelid = pg_catalog.to_regclass(#{literal(table)}) " <>
          "AND tgname = 'ehos_contract_changed') THEN " <>
          "ALTER TABLE #{table} ADD COLUMN ehos_changed_at timestamptz NOT NULL DEFAULT now(); " <>
          "END IF; END $$",
        "ALTER TABLE #{table} ALTER COLUMN ehos_changed_at SET DEFAULT clock_timestamp()"
      ] ++
        dropped ++
        [
          "CREATE TRIGGER ehos_contract_changed BEFORE INSERT OR UPDATE ON #{table} " <>
            "FOR EACH ROW EXECUTE FUNCTION ehos_contract_view_changed()",
          "CREATE TRIGGER ehos_contract_removed AFTER DELETE ON #{table} " <>
            "FOR EACH ROW EXECUTE FUNCTION ehos_contract_view_removed(#{arguments})",
          "CREATE TRIGGER ehos_contract_key_changed AFTER UPDATE ON #{table} " <>
            "FOR EACH ROW WHEN ((#{olds}) IS DISTINCT FROM (#{news})) " <>
            "EXECUTE FUNCTION ehos_contract_view_removed(#{arguments})",
          "CREATE TRIGGER ehos_contract_truncated BEFORE TRUNCATE ON #{table} " <>
            "FOR EACH STATEMENT EXECUTE FUNCTION ehos_contract_view_truncated(#{literal(name)})",
          "INSERT INTO ehos_contract_view_records (view_table, begins_at) " <>
            "VALUES (#{literal(name)}, clock_timestamp()) " <>
            "ON CONFLICT (view_table) DO UPDATE SET begins_at = EXCLUDED.begins_at"
        ]

    # The triggers go first: that takes the table's lock, so no writer keeps a key after
    # the keys are deleted, nor holds one that the delete waits for while it waits here.
    unrecord =
      dropped ++
        [
          "ALTER TABLE #{table} DROP COLUMN IF EXISTS ehos_changed_at",
          "DELETE FROM ehos_contract_view_records WHERE view_table = #{literal(name)}",
          "DELETE FROM ehos_contract_removed_keys WHERE view_table = #{literal(name)}"
        ]

    {record, unrecord}
  end

  defp identifier(name), do: ~s(") <> String.replace(name, ~s("), ~s("")) <> ~s(")
  defp literal(text), do: "'" <> String.replace(text, "'", "''") <> "'"

  @doc """
  Whether the migration `sources`, in the order they run, leave the table `name` with its
  record of changes: the last of them that calls `EhosContract.Migrations.record_changes/2`
  or `unrecord_changes/2` for the table calls the first. The name is an atom or a string,
  and a source that calls both does what it calls first, as `up/0` stands before `down/0`.
  """
  @spec recorded_by?(String.t(), [String.t()]) :: boolean()
  def recorded_by?(name, sources) do
    name = Regex.escape(name)
    call = ~r/\b(un)?record_changes\(\s*(?::#{name}|:"#{name}"|"#{name}")\s*,/

    # `(un)` is in the match only where it is there: the call alone is a record.
    case sources |> Enum.map(&Regex.run(call, &1)) |> Enum.reject(&is_nil/1) |> List.last() do
      [_record] -> true
      _unrecord_or_none -> false
    end
  end

  @doc """
  The tables of `tables` that more than one read model names, with the read models
  that name each, as `"<Contract>:<read_model>"`. Postgres keeps a quoted name's case,
  and the links refuse two names that differ only in it, so they are compared without.
  """
  @spec shared([t()]) :: [{String.t(), [String.t()]}]
  def shared(tables) do
    for {_key, [first, _ | _] = same} <- Enum.group_by(tables, &String.downcase(&1.table)) do
      {first.table, Enum.map(same, &"#{inspect(&1.contract)}:#{&1.read_model}")}
    end
  end

  @doc """
  Whether one of the migration `sources` creates the table `name`: `create table(:t, …)`
  or `(:t)`, the name an atom or a string, `create_if_not_exists` too. An `alter` or a
  `drop` does not count, nor does another table whose name starts with this one.
  """
  @spec created_by?(String.t(), [String.t()]) :: boolean()
  def created_by?(name, sources) do
    name = Regex.escape(name)

    creates =
      ~r/create(?:_if_not_exists)?\(?\s*table\(\s*(?::#{name}|:"#{name}"|"#{name}")\s*[,)]/

    Enum.any?(sources, &Regex.match?(creates, &1))
  end

  # The column type a migration adds for an Ecto type: text for a string, which an
  # identifier and an enum's member are too, and 64 bits for an integer, as the
  # engine bounds one.
  defp column_type(:string), do: :text
  defp column_type(:integer), do: :bigint
  defp column_type({:array, inner}), do: {:array, column_type(inner)}
  defp column_type(type), do: type

  @doc """
  What is wrong with the table in the database `repo` reads, against what `table`
  needs, in words: `[]` when nothing is. The table is found by its exact name in the
  current schema, as Ecto quotes it. A column the read model does not declare is the
  projection's own and is let be, unless it refuses a row written through `Row`:
  `NOT NULL` with no default, identity or generation. A narrower column of the same
  kind passes, an `int4` for an integer or a `varchar(n)` for a string, as Ecto's own
  `:integer` and `:string` write them; the generator writes the wide ones. The table of
  a read model that leaves also keeps its record of changes, as `record_changes/2` of
  `EhosContract.Migrations` adds it: the column, the four triggers with the table's key,
  and the table's row in `ehos_contract_view_records`.
  """
  @spec problems(t(), module()) :: [String.t()]
  def problems(%{table: name} = table, repo) do
    case columns_in(repo, name) do
      [] ->
        ["table #{inspect(name)} does not exist"]

      found ->
        by_name = Map.new(found, &{&1.name, &1})
        declared = MapSet.new(table.columns, &Atom.to_string(&1.name))

        missing_or_unfit =
          Enum.flat_map(table.columns, fn column ->
            case Map.fetch(by_name, Atom.to_string(column.name)) do
              :error -> ["column #{column.name} is missing"]
              {:ok, found} -> unfit(column, found)
            end
          end)

        blocking =
          for column <- found,
              not MapSet.member?(declared, column.name),
              not column.nullable and not column.fills_itself do
            "column #{column.name} is not a field of the read model, and is NOT NULL with no " <>
              "default, so no row written through its Row fits it"
          end

        key = for c <- table.columns, c.primary_key, do: Atom.to_string(c.name)
        primary = primary_key_in(repo, name)

        key_problem =
          if Enum.sort(key) == Enum.sort(primary),
            do: [],
            else: [
              "its primary key is #{inspect(primary)}, and the read model's key is #{inspect(key)}"
            ]

        record = if table.leaves, do: record_problem(table, repo, by_name), else: []

        missing_or_unfit ++ blocking ++ key_problem ++ record
    end
  end

  # What is missing from the record of changes of a table that leaves, in one sentence
  # with the call that adds it.
  defp record_problem(table, repo, columns) do
    column =
      case Map.fetch(columns, "ehos_changed_at") do
        :error -> ["column ehos_changed_at is missing"]
        {:ok, %{udt: "timestamptz", nullable: false}} -> []
        {:ok, found} -> ["column ehos_changed_at is #{found.shown}, not timestamptz NOT NULL"]
      end

    triggers = triggers_in(repo, table.table)
    arguments = [table.table | Enum.map(table.key, &Atom.to_string/1)]

    expected =
      for {name, function} <- @triggers do
        case name do
          "ehos_contract_changed" -> {name, function, []}
          "ehos_contract_truncated" -> {name, function, [table.table]}
          _removed -> {name, function, arguments}
        end
      end

    trigger =
      for {name, function, args} <- expected,
          problem = trigger_problem(name, function, args, Map.get(triggers, name)),
          do: problem

    case column ++ trigger ++ record_row(table.table, repo) do
      [] ->
        []

      found ->
        [
          "it leaves to EHOS's reader, and its table keeps no record of changes that fits " <>
            "its key: #{Enum.join(found, "; ")}. Add a migration that calls " <>
            "#{record_call(table)}, which mix ehos_contract.gen.migration --all writes when no " <>
            "migration records the table yet"
        ]
    end
  end

  # Storage below version 9 has no such table, and a query of it would raise.
  defp record_row(name, repo) do
    stored? =
      repo.query!("SELECT to_regclass('ehos_contract_view_records')::text").rows != [[nil]]

    row = "SELECT 1 FROM ehos_contract_view_records WHERE view_table = $1"

    cond do
      not stored? ->
        [
          "the engine's storage is below version 9, which EhosContract.Migrations.up(version: 9) " <>
            "adds in a migration before that one"
        ]

      repo.query!(row, [name]).rows == [] ->
        ["it has no row in ehos_contract_view_records"]

      true ->
        []
    end
  end

  defp trigger_problem(name, _function, _args, nil), do: "trigger #{name} is missing"

  defp trigger_problem(name, _function, _args, %{enabled: false}),
    do: "trigger #{name} is disabled"

  defp trigger_problem(_name, function, args, %{function: function, args: args}), do: nil

  defp trigger_problem(name, _function, _args, found),
    do: "trigger #{name} calls #{found.function} with #{inspect(found.args)}"

  defp triggers_in(repo, table) do
    %{rows: rows} =
      repo.query!(
        """
        SELECT t.tgname, p.proname, t.tgargs, t.tgenabled
        FROM pg_trigger t
        JOIN pg_class c ON c.oid = t.tgrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_proc p ON p.oid = t.tgfoid
        WHERE c.relname = $1 AND n.nspname = current_schema() AND NOT t.tgisinternal
        """,
        [table]
      )

    # Each argument ends with a zero byte.
    Map.new(rows, fn [name, function, args, enabled] ->
      {name,
       %{function: function, args: String.split(args, <<0>>, trim: true), enabled: enabled != "D"}}
    end)
  end

  defp unfit(column, found) do
    type =
      if fits?(column.type, found),
        do: [],
        else: [
          "column #{column.name} is #{found.shown}, and the field is #{inspect(column.type)}, " <>
            "stored as #{Enum.join(accepted(column.type), " or ")}"
        ]

    null =
      if not column.null and found.nullable,
        do: ["column #{column.name} takes NULL, and the field is required"],
        else: []

    type ++ null
  end

  # The Postgres types each Ecto type is stored in, by `udt_name`.
  defp accepted(:string), do: ["text", "varchar"]
  defp accepted(:integer), do: ["int8", "int4", "int2"]
  defp accepted(:boolean), do: ["bool"]
  defp accepted(:decimal), do: ["numeric"]
  defp accepted(:date), do: ["date"]

  defp accepted(type) when type in [:utc_datetime_usec, :utc_datetime],
    do: ["timestamp", "timestamptz"]

  defp accepted(:map), do: ["jsonb", "json"]
  # Postgres names an array of any depth by its element alone: `text[][]` is `_text`.
  defp accepted({:array, {:array, _} = inner}), do: accepted(inner)
  defp accepted({:array, inner}), do: Enum.map(accepted(inner), &("_" <> &1))
  defp accepted(_other), do: []

  defp fits?(type, %{udt: udt}), do: udt in accepted(type)

  defp columns_in(repo, table) do
    %{rows: rows} =
      repo.query!(
        """
        SELECT column_name, udt_name, is_nullable,
               column_default IS NOT NULL OR is_identity = 'YES' OR is_generated <> 'NEVER',
               data_type
        FROM information_schema.columns
        WHERE table_schema = current_schema() AND table_name = $1
        ORDER BY ordinal_position
        """,
        [table]
      )

    for [name, udt, nullable, fills_itself, data_type] <- rows do
      %{
        name: name,
        udt: udt,
        nullable: nullable == "YES",
        # A default, an identity or a generated column fills a row that leaves it out.
        fills_itself: fills_itself,
        shown: if(data_type == "ARRAY", do: "#{String.trim_leading(udt, "_")}[]", else: udt)
      }
    end
  end

  defp primary_key_in(repo, table) do
    %{rows: rows} =
      repo.query!(
        """
        SELECT a.attname
        FROM pg_index i
        JOIN pg_class c ON c.oid = i.indrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY(i.indkey)
        WHERE c.relname = $1 AND n.nspname = current_schema() AND i.indisprimary
        """,
        [table]
      )

    List.flatten(rows)
  end
end
