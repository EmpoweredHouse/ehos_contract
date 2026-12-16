defmodule EhosContractHost.BundleTaskTest do
  # #456, #733, #734: a project with contracts gets the bundle EHOS takes, its manifest, the
  # graph documents and the assistant document of the domain the manifest names, in bundle.json
  # with their size and SHA-256. The sandbox holds three domains, and ehos.yaml names billing.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias EhosContract.{Assistant, Model, Registry}

  @moduletag :tmp_dir

  defp sha256(path), do: :crypto.hash(:sha256, File.read!(path)) |> Base.encode16(case: :lower)

  defp described(dir, path),
    do: %{
      "path" => path,
      "bytes" => File.stat!(Path.join(dir, path)).size,
      "sha256" => sha256(Path.join(dir, path))
    }

  test "the bundle holds the manifest and each graph document, by size and digest", %{
    tmp_dir: dir
  } do
    out = Path.join(dir, "bundle")
    output = capture_io(fn -> Mix.Tasks.EhosContract.Bundle.run(["--output-dir", out]) end)

    graph = out |> Path.join("graph") |> File.ls!() |> Enum.sort()
    assert "domain.Billing.Domain.json" in graph
    assert "contract.billing.subscriptions.json" in graph
    assert output =~ "written: a bundle of #{length(graph)} graph documents in #{out}"

    index = Jason.decode!(File.read!(Path.join(out, "bundle.json")))

    assert index == %{
             "schema" => "ehos.bundle/v3",
             "manifest" => described(out, "ehos.manifest.json"),
             "graph" => Enum.map(graph, &described(out, "graph/#{&1}")),
             "assistant" => described(out, "ehos.assistant.json")
           }

    assert %{"application" => "billing"} =
             Jason.decode!(File.read!(Path.join(out, "ehos.manifest.json")))

    # Each file is what the command that writes that part alone writes.
    alone = Path.join(dir, "alone.json")
    capture_io(fn -> Mix.Tasks.EhosContract.Manifest.run(["--output", alone]) end)
    assert File.read!(alone) == File.read!(Path.join(out, "ehos.manifest.json"))

    # The graph documents are those the graph task writes for billing, and none of the
    # sandbox's other domains: the same documents, on one line, since EHOS bounds each at
    # 1 MiB of its bytes.
    every = Path.join(dir, "every")
    capture_io(fn -> Mix.Tasks.EhosContract.Graph.run(["--output-dir", every]) end)

    for name <- graph do
      bundled = File.read!(Path.join([out, "graph", name]))
      assert Jason.decode!(bundled) == Jason.decode!(File.read!(Path.join(every, name)))
      refute bundled |> String.trim_trailing("\n") |> String.contains?("\n")
    end

    assert graph ==
             every
             |> File.ls!()
             |> Enum.filter(&String.contains?(&1, ["Billing.Domain", ".billing."]))
             |> Enum.sort()

    refute "domain.Lending.Domain.json" in graph

    # The assistant document is billing's alone, as the engine writes it for its contracts and
    # process modules.
    billing? = &(Model.fetch(&1).domain == Billing.Domain)

    assert File.read!(Path.join(out, "ehos.assistant.json")) ==
             Assistant.Document.encode(
               Assistant.Document.build(
                 Enum.filter(Registry.contracts(), billing?),
                 Enum.filter(Registry.processes(), billing?)
               ),
               pretty: true
             ) <> "\n"

    # The index's keys are in the order docs/bundle.md gives them.
    assert File.read!(Path.join(out, "bundle.json")) =~
             ~r/\A\{\n  "schema": "ehos.bundle\/v3",\n  "manifest": \{\n    "path": "ehos.manifest.json",\n    "bytes": \d+,\n    "sha256": "[0-9a-f]{64}"\n  \},\n  "graph": \[.*\],\n  "assistant": \{\n    "path": "ehos.assistant.json",\n/s
  end
end
