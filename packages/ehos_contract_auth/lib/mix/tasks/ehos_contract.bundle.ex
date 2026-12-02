defmodule Mix.Tasks.EhosContract.Bundle do
  # The bundle's format is EHOS's.
  @shortdoc "Writes the files a deployment takes, with bundle.json, their index"

  @moduledoc """
  Writes a bundle, the files EHOS takes with an image to deploy it, into a directory
  that does not exist yet or is empty:

      mix ehos_contract.bundle --output-dir bundle
      mix ehos_contract.bundle --output-dir bundle --ehos-yaml deploy/ehos.yaml

  - `ehos.manifest.json`, the manifest, as `mix ehos_contract.manifest` writes it from
    `ehos.yaml`, which `--ehos-yaml` names as it does there;
  - `graph/`, every graph document of the application, as
    `mix ehos_contract.graph --output-dir` writes them; empty for one with no contracts;
  - `ehos.assistant.json`, what the application opens to an AI assistant, as
    `mix ehos_contract.assistant --output` writes it; it lists no capabilities when the
    application opens none;
  - `bundle.json`, the index: the bundle's version, `ehos.bundle/v3`, and each file by its path,
    its size and its SHA-256 (`EhosContract.Auth.Bundle`).

  EHOS takes a bundle of `ehos.bundle/v3` only once it reads that version.

  It refuses a directory that holds anything, so a document of a contract removed since an earlier
  run is never sent with the rest. The index is checked against EHOS's schema and the rules EHOS
  keeps beside it before it is written; a bundle EHOS would refuse is refused here, with every
  reason, and the files written for it are removed.

  The three commands it runs stay, each writing one part of a bundle.
  """

  use Boundary, classify_to: EhosContract.Auth
  use Mix.Task

  alias EhosContract.Auth.Bundle

  @manifest "ehos.manifest.json"
  @graph "graph"
  @assistant "ehos.assistant.json"

  @impl Mix.Task
  def run(args) do
    {opts, rest, invalid} =
      OptionParser.parse(args, strict: [output_dir: :string, ehos_yaml: :string])

    cond do
      option =
          Enum.find_value(invalid, fn
            {option, nil} -> option in ~w(--output-dir --ehos-yaml) && option
            _ -> nil
          end) ->
        Mix.raise("#{option} needs a value")

      invalid != [] ->
        Mix.raise("unknown options: #{Enum.map_join(invalid, " ", &elem(&1, 0))}")

      rest != [] ->
        Mix.raise("unexpected arguments: #{Enum.join(rest, " ")}")

      opts[:output_dir] in [nil, ""] ->
        Mix.raise("say where the bundle goes: --output-dir <dir>")

      true ->
        :ok
    end

    dir = opts[:output_dir]
    created? = empty!(dir)

    # A compilation or a start that fails exits rather than raises: each leaves nothing behind.
    try do
      write(dir, opts)
    catch
      kind, reason ->
        clear(dir, created?)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  defp write(dir, opts) do
    ehos_yaml = if opts[:ehos_yaml], do: ["--ehos-yaml", opts[:ehos_yaml]], else: []

    Mix.Task.rerun("ehos_contract.manifest", ["--output", Path.join(dir, @manifest) | ehos_yaml])
    Mix.Task.rerun("ehos_contract.graph", ["--output-dir", Path.join(dir, @graph)])
    Mix.Task.rerun("ehos_contract.assistant", ["--output", Path.join(dir, @assistant)])

    graph =
      Path.join(dir, @graph)
      |> File.ls!()
      |> Enum.map(&"#{@graph}/#{&1}")

    # Where case is ignored, two documents whose names differ only in it are one file.
    if length(graph) != documents(),
      do:
        Mix.raise(
          "#{documents()} graph documents were written, and #{dir}/#{@graph} holds " <>
            "#{length(graph)} files: two names may differ only in case on a file system that " <>
            "ignores it, or something else wrote there during the run"
        )

    case Bundle.index(dir, @manifest, graph, @assistant) do
      {:ok, index} ->
        File.write!(Path.join(dir, "bundle.json"), [
          Jason.encode_to_iodata!(index, pretty: true),
          "\n"
        ])

        Mix.shell().info("written: a bundle of #{length(graph)} graph documents in #{dir}")

      {:error, reasons} ->
        Mix.raise(
          "the bundle is refused, as EHOS would refuse it:\n" <>
            Enum.map_join(reasons, "\n", &"  #{&1}")
        )
    end
  end

  # As `ehos_contract.graph --output-dir` writes them: each domain's, contract's and process
  # module's, from the registry it loaded.
  defp documents,
    do:
      length(EhosContract.Registry.domains()) + length(EhosContract.Registry.contracts()) +
        length(EhosContract.Registry.processes())

  # Whether it is made here: an empty directory that was there is left, emptied, on a refusal.
  defp empty!(dir) do
    case File.ls(dir) do
      {:ok, []} ->
        false

      {:ok, _files} ->
        Mix.raise("#{dir} holds files already; --output-dir writes into an empty one")

      {:error, :enoent} ->
        true

      {:error, reason} ->
        Mix.raise("cannot read #{dir}: #{:file.format_error(reason)}")
    end
  end

  # Only what this run writes, by name, and the directory when this run made it and it is empty:
  # whatever another process put there meanwhile stays.
  defp clear(dir, created?) do
    for name <- ["bundle.json", @manifest, @assistant], do: File.rm(Path.join(dir, name))
    File.rm_rf(Path.join(dir, @graph))
    if created?, do: File.rmdir(dir)
  end
end
