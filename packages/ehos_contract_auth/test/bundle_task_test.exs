defmodule EhosContract.Auth.BundleTaskTest do
  @moduledoc """
  #456, #733: `mix ehos_contract.bundle` writes the manifest, the graph documents, the assistant
  document and `bundle.json`, which names each with its size and SHA-256, and writes nothing EHOS
  would refuse.
  This package's own application holds no contracts, so here a bundle is refused as its manifest
  is; the sandbox's test writes one. Not async: it runs Mix tasks.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias EhosContract.Auth.Bundle
  alias Mix.Tasks.EhosContract.Bundle, as: Task

  @moduletag :tmp_dir

  @ehos_yaml """
  schema: ehos.yaml/v1
  serves:
    - name: web
      port: 4000
  health:
    port: 4001
    ready: /health/ready
    live: /health/live
  """

  defp ehos_yaml(dir) do
    path = Path.join(dir, "ehos.yaml")
    File.write!(path, @ehos_yaml)
    path
  end

  @assistant "ehos.assistant.json"

  # A manifest, an assistant document and an empty graph/, for an index of files made up here.
  defp written(dir) do
    File.write!(Path.join(dir, "ehos.manifest.json"), "{}")
    File.write!(Path.join(dir, @assistant), "{}")
    File.mkdir_p!(Path.join(dir, "graph"))
  end

  defp sha256(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  defp refused(args) do
    error = assert_raise Mix.Error, fn -> capture_io(fn -> Task.run(args) end) end
    error.message
  end

  # A manifest offers what the contracts declare, so a project with none has no manifest to send.
  test "a project with no contracts is refused, as its manifest is, and leaves nothing", %{
    tmp_dir: dir
  } do
    out = Path.join(dir, "bundle")

    assert refused(["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)]) ==
             "no EhosContract.Domain is registered"

    refute File.exists?(out)

    File.mkdir_p!(out)
    assert refused(["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)]) =~ "no EhosContract"
    assert File.ls!(out) == []
  end

  test "a directory that holds anything is refused, and left as it was", %{tmp_dir: dir} do
    out = Path.join(dir, "bundle")
    File.mkdir_p!(out)
    File.write!(Path.join(out, "old.json"), "{}")

    assert refused(["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)]) ==
             "#{out} holds files already; --output-dir writes into an empty one"

    assert File.ls!(out) == ["old.json"]
  end

  test "an ehos.yaml EHOS refuses writes no bundle, and leaves no directory", %{tmp_dir: dir} do
    bad = Path.join(dir, "ehos.yaml")
    File.write!(bad, "schema: ehos.yaml/v1\n")
    out = Path.join(dir, "bundle")

    assert refused(["--output-dir", out, "--ehos-yaml", bad]) =~
             "is refused, as EHOS would refuse it"

    refute File.exists?(out)
  end

  test "its arguments are said as the manifest's are", %{tmp_dir: dir} do
    assert refused([]) == "say where the bundle goes: --output-dir <dir>"
    assert refused(["--output-dir"]) == "--output-dir needs a value"
    assert refused(["--output-dir", dir, "--output", "x"]) == "unknown options: --output"
    assert refused(["--output-dir", dir, "extra"]) == "unexpected arguments: extra"
  end

  describe "the index" do
    test "is ehos.bundle/v3 and names the assistant document by its size and SHA-256", %{
      tmp_dir: dir
    } do
      written(dir)
      File.write!(Path.join(dir, "graph/domain.A.json"), "{}")
      File.write!(Path.join(dir, @assistant), ~s({"schema":"ehos.assistant/v1"}\n))

      assert {:ok, index} =
               Bundle.index(dir, "ehos.manifest.json", ["graph/domain.A.json"], @assistant)

      assert Jason.decode!(Jason.encode!(index)) == %{
               "schema" => "ehos.bundle/v3",
               "manifest" => %{
                 "path" => "ehos.manifest.json",
                 "bytes" => 2,
                 "sha256" => sha256("{}")
               },
               "graph" => [
                 %{"path" => "graph/domain.A.json", "bytes" => 2, "sha256" => sha256("{}")}
               ],
               "assistant" => %{
                 "path" => @assistant,
                 "bytes" => 31,
                 "sha256" => sha256(~s({"schema":"ehos.assistant/v1"}\n))
               }
             }

      assert Enum.map(index.values, &elem(&1, 0)) == ~w(schema manifest graph assistant)
    end

    # This package's own application opens nothing: the document lists no capabilities, and the
    # index takes it.
    test "takes the document of an application that opens nothing", %{tmp_dir: dir} do
      written(dir)
      path = Path.join(dir, @assistant)
      capture_io(fn -> Mix.Tasks.EhosContract.Assistant.run(["--output", path]) end)

      assert Jason.decode!(File.read!(path)) == %{
               "schema" => "ehos.assistant/v1",
               "capabilities" => [],
               "contracts" => [],
               "processes" => []
             }

      assert {:ok, index} = Bundle.index(dir, "ehos.manifest.json", [], @assistant)
      document = File.read!(path)

      assert Jason.decode!(Jason.encode!(index))["assistant"] == %{
               "path" => @assistant,
               "bytes" => byte_size(document),
               "sha256" => sha256(document)
             }
    end

    test "keeps the assistant document to 1 MiB", %{tmp_dir: dir} do
      written(dir)
      File.write!(Path.join(dir, @assistant), String.duplicate(" ", 1_048_577))

      assert Bundle.index(dir, "ehos.manifest.json", [], @assistant) ==
               {:error, ["ehos.assistant.json is larger than the 1048576 bytes EHOS reads"]}
    end

    test "is refused as EHOS refuses it: a name the schema does not take", %{tmp_dir: dir} do
      written(dir)
      File.write!(Path.join(dir, "graph/.hidden.json"), "{}")

      assert {:error, [reason]} =
               Bundle.index(dir, "ehos.manifest.json", ["graph/.hidden.json"], @assistant)

      assert reason =~ "bundle.json at /graph/0/path"
    end

    test "names a path once, without regard to case", %{tmp_dir: dir} do
      written(dir)
      # Two files where case counts, one where it is ignored: the names are refused either way.
      File.write!(Path.join(dir, "graph/a.json"), "{}")
      File.write!(Path.join(dir, "graph/A.json"), "{}")

      assert {:error, [reason]} =
               Bundle.index(
                 dir,
                 "ehos.manifest.json",
                 ["graph/a.json", "graph/A.json"],
                 @assistant
               )

      assert reason =~ "name one file where case is ignored"
    end

    test "keeps the graph documents to 32 MiB in all", %{tmp_dir: dir} do
      written(dir)
      full = String.duplicate(" ", 1_048_576)
      paths = for n <- 1..33, do: "graph/c#{n}.json"
      for path <- paths, do: File.write!(Path.join(dir, path), full)

      assert Bundle.index(dir, "ehos.manifest.json", paths, @assistant) ==
               {:error, ["the graph documents hold 34603008 bytes; EHOS takes at most 33554432"]}

      assert {:ok, _index} =
               Bundle.index(dir, "ehos.manifest.json", Enum.take(paths, 32), @assistant)
    end

    test "keeps 512 documents at most, and 1 MiB each, refused before any file is read", %{
      tmp_dir: dir
    } do
      written(dir)
      File.write!(Path.join(dir, "graph/big.json"), String.duplicate(" ", 1_048_577))

      assert Bundle.index(dir, "ehos.manifest.json", ["graph/big.json"], @assistant) ==
               {:error, ["graph/big.json is larger than the 1048576 bytes EHOS reads"]}

      # None of these is there: their number alone refuses them.
      many = for n <- 1..513, do: "graph/c#{n}.json"

      assert Bundle.index(dir, "ehos.manifest.json", many, @assistant) ==
               {:error, ["the bundle holds 513 graph documents; EHOS takes at most 512"]}
    end
  end

  describe "the schema" do
    test "is EHOS's ehos.bundle/v3, byte for byte" do
      # EHOS's `priv/schemas/ehos.bundle/v3.json`, as EHOS defined it on 2 December 2026. A new
      # hash here is a new copy of EHOS's file, never an edit of this one.
      document = File.read!(Bundle.schema_file())

      assert sha256(document) ==
               "36b81e621d5f88a6e30386982e77ec63ff37c91eb57c47f6dda5eaf6fb54a70e"

      assert Jason.decode!(document)["title"] == "ehos.bundle/v3"
      assert Bundle.version() == "ehos.bundle/v3"
    end
  end
end
