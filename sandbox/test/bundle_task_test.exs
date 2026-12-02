defmodule EhosContractHost.BundleTaskTest do
  # #456, #733, #734: a project with contracts gets the bundle EHOS takes, its manifest, the
  # graph documents and the assistant document of the domain the manifest names, in bundle.json
  # with their size and SHA-256. The sandbox holds three domains, and ehos.yaml names billing.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias EhosContract.{Assistant, Graph, Model, Registry}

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
    Mix.Task.reenable("ehos_contract.manifest")
    capture_io(fn -> Mix.Tasks.EhosContract.Manifest.run(["--output", alone]) end)
    assert File.read!(alone) == File.read!(Path.join(out, "ehos.manifest.json"))

    # The graph documents and the assistant document are billing's alone, as the engine
    # writes them for its contracts and process modules.
    billing =
      Enum.filter(
        Registry.contracts() ++ Registry.processes(),
        &(Model.fetch(&1).domain == Billing.Domain)
      )

    {processes, contracts} = Enum.split_with(billing, &(Model.fetch(&1).kind == :process))

    documents =
      [Graph.Document.domain(Billing.Domain, billing)] ++
        Enum.map(contracts, &Graph.Document.contract/1) ++
        Enum.map(processes, &Graph.Document.process/1)

    assert graph == Enum.sort(for d <- documents, do: "#{d["kind"]}.#{d[d["kind"]]}.json")

    for d <- documents,
        do:
          assert(
            File.read!(Path.join(out, "graph/#{d["kind"]}.#{d[d["kind"]]}.json")) ==
              Graph.Document.encode(d, pretty: true) <> "\n"
          )

    assert File.read!(Path.join(out, "ehos.assistant.json")) ==
             Assistant.Document.encode(Assistant.Document.build(contracts, processes),
               pretty: true
             ) <> "\n"

    # The index's keys are in the order docs/bundle.md gives them.
    assert File.read!(Path.join(out, "bundle.json")) =~
             ~r/\A\{\n  "schema": "ehos.bundle\/v3",\n  "manifest": \{\n    "path": "ehos.manifest.json",\n    "bytes": \d+,\n    "sha256": "[0-9a-f]{64}"\n  \},\n  "graph": \[.*\],\n  "assistant": \{\n    "path": "ehos.assistant.json",\n/s
  end
end
