defmodule EhosContract.Auth.Bundle do
  @moduledoc """
  A bundle's index, `bundle.json`: the files a deployment of one image takes,
  written together by `mix ehos_contract.bundle`, each named by its path, its size and its
  SHA-256. EHOS owns the format, and explains it in its `docs/bundle.md`.

  `index/5` makes the index of a manifest, graph documents, an assistant document and, when
  the application lets a read model out, its export document, all already written. It checks
  the index as EHOS will: against the JSON Schema of its version in this package's
  `priv/schemas/ehos.bundle/`, and the two rules EHOS keeps beside it, the graph documents at
  most 33554432 bytes in all and each path named once, without regard to case.

  An index without an export document is `ehos.bundle/v3`, whose schema is EHOS's own, copied
  unchanged. An index with one is `ehos.bundle/v4`: EHOS's v3 and the export document, its
  rules written here in this package's words.
  """

  alias EhosContract.Auth.EhosYaml.Schema.Ecma

  @v3 "ehos.bundle/v3"
  @v4 "ehos.bundle/v4"
  @versions [@v3, @v4]
  @dir Path.expand("../../../priv/schemas", __DIR__)
  @files Map.new(@versions, &{&1, Path.join(@dir, &1 <> ".json")})
  for {_version, file} <- @files, do: @external_resource(file)

  @schemas Map.new(@files, fn {version, file} ->
             {version, file |> File.read!() |> Jason.decode!()}
           end)
  @max_graph_bytes 33_554_432
  @max_graph 512
  @max_file 1_048_576

  @doc """
  The versions of `bundle.json` this package writes: `ehos.bundle/v3` for an application that
  lets no read model out, `ehos.bundle/v4` for one that does, since a contract of it marks one
  with `ei:`.

      Bundle.versions()
      #=> ["ehos.bundle/v3", "ehos.bundle/v4"]
  """
  @spec versions() :: [String.t()]
  def versions, do: @versions

  @doc """
  The version of `bundle.json` this package writes for an application that lets no read model
  out, `ehos.bundle/v3`. `versions/0` lists both; an index says its own under `schema`.
  """
  @spec version() :: String.t()
  def version, do: @v3

  @doc """
  The path of the JSON Schema of `version`, one of `versions/0`. Without an argument, the schema
  of `version/0`. For any other version, it raises `KeyError`.

      index = "bundle/bundle.json" |> File.read!() |> Jason.decode!()
      schema = index["schema"] |> Bundle.schema_file() |> File.read!() |> Jason.decode!()
  """
  @spec schema_file(String.t()) :: Path.t()
  def schema_file(version \\ version()), do: Map.fetch!(@files, version)

  @doc """
  The index of the bundle in `dir`: its manifest at `manifest`, its graph documents at `graph`, its
  assistant document at `assistant` and its export document at `export`, `nil` when it has none,
  each a path relative to `dir`. `{:ok, index}` as `bundle.json` holds it, keys in the order of
  EHOS's schema, or `{:error, reasons}` for one EHOS would refuse.

      Bundle.index("bundle", "ehos.manifest.json", ["graph/domain.Billing.Domain.json"],
        "ehos.assistant.json", "ei_export.json")
  """
  @spec index(Path.t(), String.t(), [String.t()], String.t(), String.t() | nil) ::
          {:ok, Jason.OrderedObject.t()} | {:error, [String.t()]}
  def index(dir, manifest, graph, assistant, export \\ nil) do
    files = [manifest, assistant] ++ List.wrap(export)

    with :ok <- counted(graph),
         :ok <- sized(dir, files ++ graph) do
      described(dir, manifest, graph, assistant, export)
    end
  end

  # What EHOS would refuse for its number or its size is refused before any file is read.
  defp counted(graph) when length(graph) > @max_graph,
    do:
      {:error,
       ["the bundle holds #{length(graph)} graph documents; EHOS takes at most #{@max_graph}"]}

  defp counted(_graph), do: :ok

  defp sized(dir, paths) do
    case Enum.filter(paths, &(File.stat!(Path.join(dir, &1)).size > @max_file)) do
      [] ->
        :ok

      large ->
        {:error,
         for(path <- large, do: "#{path} is larger than the #{@max_file} bytes EHOS reads")}
    end
  end

  defp described(dir, manifest, graph, assistant, export) do
    graph = Enum.map(Enum.sort(graph), &described(dir, &1))
    [manifest, assistant] = Enum.map([manifest, assistant], &described(dir, &1))
    {version, export} = exported(dir, export)

    entries =
      [{"schema", version}, {"manifest", manifest}, {"graph", graph}, {"assistant", assistant}] ++
        Enum.map(export, &{"ei_export", &1})

    with :ok <- schema(version, Map.new(entries)),
         :ok <- total(graph),
         :ok <- once([manifest, assistant | graph] ++ export) do
      {:ok, Jason.OrderedObject.new(Enum.map(entries, &ordered/1))}
    end
  end

  defp described(dir, path) do
    bytes = File.read!(Path.join(dir, path))

    %{
      "path" => path,
      "bytes" => byte_size(bytes),
      "sha256" => :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
    }
  end

  # An index names an export document only from `ehos.bundle/v4`, and one without it is v3.
  defp exported(_dir, nil), do: {@v3, []}
  defp exported(dir, export), do: {@v4, [described(dir, export)]}

  defp ordered({"schema", version}), do: {"schema", version}
  defp ordered({"graph", graph}), do: {"graph", Enum.map(graph, &file/1)}
  defp ordered({key, described}), do: {key, file(described)}

  defp file(described),
    do: Jason.OrderedObject.new(for key <- ~w(path bytes sha256), do: {key, described[key]})

  # JSV's built schema holds compiled patterns, which a module attribute cannot, so it is built at
  # each check, with each pattern's `$` read as EHOS reads it.
  defp schema(version, index) do
    case JSV.validate(index, JSV.build!(Ecma.schema(Map.fetch!(@schemas, version)))) do
      {:ok, _valid} ->
        :ok

      {:error, error} ->
        reasons =
          error
          |> JSV.normalize_error()
          |> Map.fetch!(:details)
          |> Enum.flat_map(fn unit ->
            for %{kind: kind, message: message} <- unit.errors,
                kind not in [:properties, :items, :additionalProperties, :"$ref", :allOf],
                do: "#{location(unit.instanceLocation)}: #{message}"
          end)
          |> Enum.uniq()

        {:error, reasons}
    end
  end

  defp location("#"), do: "bundle.json"
  defp location("#" <> pointer), do: "bundle.json at #{pointer}"

  defp total(graph) do
    total = graph |> Enum.map(& &1["bytes"]) |> Enum.sum()

    if total > @max_graph_bytes,
      do:
        {:error,
         ["the graph documents hold #{total} bytes; EHOS takes at most #{@max_graph_bytes}"]},
      else: :ok
  end

  defp once(files) do
    repeated =
      files
      |> Enum.map(& &1["path"])
      |> Enum.group_by(&String.downcase/1)
      |> Enum.filter(fn {_key, paths} -> length(paths) > 1 end)

    case repeated do
      [] ->
        :ok

      _repeated ->
        {:error,
         for(
           {_key, paths} <- repeated,
           do: "#{Enum.join(paths, " and ")} name one file where case is ignored"
         )}
    end
  end
end
