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
  - `graph/`, the graph documents of the manifest's domain: its own, its contracts' and its
    process modules', each as `mix ehos_contract.graph --output-dir` writes it;
  - `ehos.assistant.json`, what the manifest's domain opens to an AI assistant: the document
    `mix ehos_contract.assistant` would write if the project held that domain alone; it lists no
    capabilities when the domain opens none;
  - `bundle.json`, the index: the bundle's version, `ehos.bundle/v3`, and each file by its path,
    its size and its SHA-256 (`EhosContract.Auth.Bundle`).

  The manifest names one application, which is one domain. A project whose
  `config :ehos_contract, applications:` holds other domains too sends nothing of theirs: a
  capability another domain opens to an assistant is not offered under this application.

  EHOS takes a bundle of `ehos.bundle/v3` only once it reads that version.

  It refuses a directory that holds anything, so a document of a contract removed since an earlier
  run is never sent with the rest. It also refuses an output directory, or a directory above it,
  that any user can write to and that has no sticky bit: another user could put a link in place
  of a file the bundle writes or removes. The index is checked against EHOS's schema and the rules
  EHOS keeps beside it before it is written; a bundle EHOS would refuse is refused here, with
  every reason, and each path the run wrote is removed, a directory only when it is empty. A path
  the run did not write stays, with what another process wrote there.

  `mix ehos_contract.manifest`, `mix ehos_contract.graph` and `mix ehos_contract.assistant` stay,
  each writing one part of a bundle; the last two write every domain of the project.
  """

  use Boundary, classify_to: EhosContract.Auth
  use Mix.Task

  alias EhosContract.Assistant
  alias EhosContract.Auth.Bundle
  alias EhosContract.{Graph, Model, Registry}

  @manifest "ehos.manifest.json"
  @graph "graph"
  @assistant "ehos.assistant.json"
  @created {__MODULE__, :created}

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

    # Each step that makes a path records it here, where a refusal raised out of a later step does
    # not lose it, so that a refusal removes what this run made and nothing else.
    Process.put(@created, [])

    # A compilation or a start that fails exits rather than raises: each leaves nothing behind.
    try do
      trusted!(dir)
      write(dir, opts)
    catch
      kind, reason ->
        clear(dir, created?)
        :erlang.raise(kind, reason, __STACKTRACE__)
    after
      Process.delete(@created)
    end
  end

  defp write(dir, opts) do
    manifest = Mix.Tasks.EhosContract.Manifest.document!(opts[:ehos_yaml])
    create!(dir, @manifest, [Jason.encode_to_iodata!(manifest, pretty: true), "\n"])
    Mix.shell().info("written: #{Path.join(dir, @manifest)}")

    {domain, contracts, processes} = scope(dir)
    graph = write_graph(dir, domain, contracts, processes)
    write_assistant(dir, contracts, processes)

    case Bundle.index(dir, @manifest, graph, @assistant) do
      {:ok, index} ->
        create!(dir, "bundle.json", [Jason.encode_to_iodata!(index, pretty: true), "\n"])

        Mix.shell().info("written: a bundle of #{length(graph)} graph documents in #{dir}")

      {:error, reasons} ->
        Mix.raise(
          "the bundle is refused, as EHOS would refuse it:\n" <>
            Enum.map_join(reasons, "\n", &"  #{&1}")
        )
    end
  end

  # The domain the manifest was written for, by the application it names, which is that
  # domain's `name:`, and the contracts and process modules that name it. Building the manifest,
  # just before, loaded the registry.
  defp scope(dir) do
    application =
      Path.join(dir, @manifest) |> File.read!() |> Jason.decode!() |> Map.fetch!("application")

    # The manifest's domain has contracts, and no other domain with contracts has its name: a
    # domain of that name without contracts is not the one it was written for.
    contracted = MapSet.new(Registry.contracts(), &Model.fetch(&1).domain)

    domain =
      case Enum.filter(
             Registry.domains(),
             &(&1 in contracted and to_string(Model.fetch(&1).name) == application)
           ) do
        [domain] ->
          domain

        _none_or_many ->
          Mix.raise(
            "the manifest names the application #{application}, and not exactly one domain " <>
              "with contracts has that name"
          )
      end

    of_domain = &(Model.fetch(&1).domain == domain)

    {domain, Enum.filter(Registry.contracts(), of_domain),
     Enum.filter(Registry.processes(), of_domain)}
  end

  # Each document named as `ehos_contract.graph --output-dir` names it.
  defp write_graph(dir, domain, contracts, processes) do
    documents =
      [Graph.Document.domain(domain, contracts ++ processes)] ++
        Enum.map(contracts, &Graph.Document.contract/1) ++
        Enum.map(processes, &Graph.Document.process/1)

    case File.mkdir(Path.join(dir, @graph)) do
      :ok -> made({:dir, @graph})
      {:error, reason} -> Mix.raise("cannot make #{dir}/#{@graph}: #{:file.format_error(reason)}")
    end

    names =
      for document <- documents do
        name = "#{@graph}/#{document["kind"]}.#{document[document["kind"]]}.json"
        create!(dir, name, [Graph.Document.encode(document, pretty: true), "\n"])
        name
      end

    Enum.sort(names)
  end

  defp write_assistant(dir, contracts, processes) do
    document =
      try do
        Assistant.Document.build(contracts, processes)
      rescue
        error in ArgumentError -> Mix.raise(Exception.message(error))
      end

    create!(dir, @assistant, [Assistant.Document.encode(document, pretty: true), "\n"])
  end

  # A new file, never one already there or a link put in its place during the run. Where case
  # is ignored, two graph documents whose names differ only in it are one file, and the second
  # is refused here. It is recorded once it exists, before it is written, so a refusal removes a
  # file whose write failed half way too.
  defp create!(dir, name, data) do
    case File.open(Path.join(dir, name), [:write, :exclusive, :binary]) do
      {:ok, file} ->
        made({:file, name})
        # A file system may report a failed write only when the file is closed.
        written = :file.write(file, data)
        closed = File.close(file)
        written!(if(written == :ok, do: closed, else: written), dir, name)

      {:error, :eexist} ->
        Mix.raise(
          "#{dir}/#{name} is there already: two names may differ only in case on a file " <>
            "system that ignores it, or something else wrote there during the run"
        )

      {:error, reason} ->
        Mix.raise("cannot write #{dir}/#{name}: #{:file.format_error(reason)}")
    end
  end

  defp written!(:ok, _dir, _name), do: :ok

  defp written!({:error, reason}, dir, name),
    do: Mix.raise("cannot write #{dir}/#{name}: #{:file.format_error(reason)}")

  # Whether it is made here: an empty directory that was there is left, emptied, on a refusal.
  defp empty!(dir) do
    case File.ls(dir) do
      {:ok, []} ->
        false

      {:ok, _files} ->
        Mix.raise("#{dir} holds files already; --output-dir writes into an empty one")

      {:error, :enoent} ->
        make!(dir)

      {:error, reason} ->
        Mix.raise("cannot read #{dir}: #{:file.format_error(reason)}")
    end
  end

  # Made here, not by the first file written into it, so that a directory another process made
  # since it was looked at is refused, and never removed as this run's.
  defp make!(dir) do
    File.mkdir_p!(Path.dirname(dir))

    case File.mkdir(dir) do
      :ok ->
        true

      {:error, :eexist} ->
        Mix.raise("#{dir} was made by something else during the run")

      {:error, reason} ->
        Mix.raise("cannot make #{dir}: #{:file.format_error(reason)}")
    end
  end

  # Another user who can write to the output directory, or to a directory above it, could put a
  # link in place of a path this run writes or removes. The sticky bit, as /tmp has, lets no one
  # else rename or remove what this run made there. The group is trusted: a umask of 002 makes
  # every directory writable by its owner's own group. Windows keeps no such bits.
  defp trusted!(dir) do
    unless match?({:win32, _}, :os.type()) do
      dir
      |> Path.expand()
      |> Path.split()
      |> Enum.scan(&Path.join(&2, &1))
      |> Enum.each(&trusted_directory!/1)
    end
  end

  defp trusted_directory!(path) do
    case File.stat(path) do
      {:ok, %File.Stat{mode: mode}} when Bitwise.band(mode, 0o1002) == 0o002 ->
        Mix.raise(
          "any user can write to #{path}, which has no sticky bit, so another user could put a " <>
            "link in place of a file the bundle writes; remove that permission (chmod o-w), or " <>
            "write the bundle elsewhere"
        )

      _other ->
        :ok
    end
  end

  # A path relative to the output directory.
  defp made(entry), do: Process.put(@created, [entry | Process.get(@created)])

  # The paths this run wrote, the last first, and the directory when this run made it; a directory
  # only when it is empty, so what another process put into one stays. A path another process
  # wrote first is refused and never recorded, so it stays too. A recorded path goes even if
  # another process wrote over it. A remove follows a link in the path, so a path is removed only
  # while each directory between it and the output directory is still one, not a link put in
  # place of `graph/` during the run. Erlang has no unlinkat, so a link put there between the
  # check and the remove is still followed; `trusted!/1` leaves that to the user and the group.
  # The output directory itself may be a link, as the person named it.
  defp clear(dir, created?) do
    for {kind, name} <- Process.get(@created), folders?(dir, name), do: remove(kind, dir, name)
    if created?, do: File.rmdir(dir)
  end

  defp folders?(dir, name) do
    name
    |> Path.split()
    |> Enum.drop(-1)
    |> Enum.scan(dir, &Path.join(&2, &1))
    |> Enum.all?(&match?({:ok, %File.Stat{type: :directory}}, File.lstat(&1)))
  end

  defp remove(:file, dir, name), do: File.rm(Path.join(dir, name))
  defp remove(:dir, dir, name), do: File.rmdir(Path.join(dir, name))
end
