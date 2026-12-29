defmodule EhosContract.Auth.BundleTaskTest do
  @moduledoc """
  #456, #733: `mix ehos_contract.bundle` writes the manifest, the graph documents, the assistant
  document and `bundle.json`, which names each with its size and SHA-256, and writes nothing EHOS
  would refuse.
  This package's own application holds no contracts, so a bundle of it is refused as its manifest
  is; two invented domains loaded here, and the sandbox's test, write one (#734, #735).
  Not async: it runs Mix tasks.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias EhosContract.{Assistant, EiExport, Graph}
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
  @export "ei_export.json"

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

  # Invented for these tests: a clinic, its domain the module `domain`, whose one contract opens
  # six commands to an assistant as `exposure`, and first runs the function `:on_exposure` names,
  # if any: the assistant step asks it after the graph documents are written. It is compiled
  # here, where the compiler's check of the whole project never sees it, and loaded as an OTP
  # application so that the engine's scan finds it as it finds a host's.
  defp clinic(app, domain, exposure) do
    source = """
    defmodule #{domain} do
      use EhosContract.Domain, name: :clinic, language: :en

      subdomain(:core, "Core", type: :core)
      context(:visits, "Visits", subdomain: :core)
      actor(:nurse, :human, "Nurse")
    end

    defmodule #{inspect(__MODULE__)}.#{Macro.camelize(Atom.to_string(app))} do
      @behaviour EhosContract.Assistant
      use EhosContract.Contract, domain: #{domain}, context: :visits, id: "clinic.visits"

      aggregate :visit, "Visit" do
        identity(:visit_id)

        for n <- 1..6 do
          command(:"step_\#{n}", "Step \#{n}", by: :nurse, emits: :"stepped_\#{n}")
          event(:"stepped_\#{n}", "Stepped \#{n}")
        end
      end

      @impl EhosContract.Assistant
      def exposure(_capability) do
        if meanwhile = Process.get(:on_exposure), do: meanwhile.()
        #{inspect(exposure)}
      end

      @impl EhosContract.Assistant
      def guidance(_capability), do: nil

      @impl EhosContract.Assistant
      def confirm?(_capability), do: false
    end
    """

    modules = for {module, _binary} <- Code.compile_string(source), do: module

    :application.unload(app)

    :ok =
      :application.load(
        {:application, app,
         [description: ~c"clinic", vsn: ~c"0", modules: modules, registered: [], applications: []]}
      )

    engine = Application.get_env(:ehos_contract, :applications)

    # The registry keeps the last scan: scanned again, it holds no clinic for a later test.
    on_exit(fn ->
      Application.put_env(:ehos_contract, :applications, engine)
      :application.unload(app)
      EhosContract.Registry.load!()
    end)

    Application.put_env(:ehos_contract, :applications, [app])
  end

  # What a refused run printed, and its message.
  defp refused_after(args) do
    {error, output} = with_io(fn -> assert_raise(Mix.Error, fn -> Task.run(args) end) end)
    {error.message, output}
  end

  # Each step writes before the next runs. A step that refuses leaves none of what the steps
  # before it wrote, in a directory the run made and in an empty one it was given. Only the
  # assistant document refuses E4, and only the index a path's length, so each refusal names
  # its step.
  defp leaves_nothing(dir, refusal) do
    out = Path.join(dir, "bundle")
    args = ["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)]

    {message, output} = refused_after(args)
    assert message =~ refusal
    refute File.exists?(out)

    File.mkdir_p!(out)
    {message, _output} = refused_after(args)
    assert message =~ refusal
    assert File.ls!(out) == []

    output
  end

  test "an assistant document refused after the manifest leaves nothing", %{
    tmp_dir: dir
  } do
    clinic(:bundle_featured, "#{inspect(__MODULE__)}.FeaturedDomain", :featured)
    output = leaves_nothing(dir, "E4: 6 capabilities are featured")

    assert output =~ "written: #{dir}/bundle/ehos.manifest.json"
  end

  # The domain's graph path, graph/domain.<module>.json, is 258 characters, over the 255 EHOS
  # takes; its file name, 252, is one a file system holds. So the index is refused only after
  # the assistant document is written.
  test "an index refused after the assistant document leaves it too", %{tmp_dir: dir} do
    prefix = inspect(__MODULE__) <> "."
    domain = prefix <> String.duplicate("L", 240 - String.length(prefix))
    clinic(:bundle_long, domain, :listed)

    output = leaves_nothing(dir, "/path: value length must be at most 255 but is 258")
    assert output =~ "written: #{dir}/bundle/ehos.manifest.json"
  end

  # Another process, played by the shell: when the manifest step says it has written, it writes
  # the files `:meanwhile` names, before the bundle's next step runs.
  defmodule Meanwhile do
    @behaviour Mix.Shell

    @impl Mix.Shell
    def info(message) do
      if String.ends_with?(IO.chardata_to_string(message), "/ehos.manifest.json") do
        for {path, data} <- Process.get(:meanwhile) do
          File.mkdir_p!(Path.dirname(path))
          File.write!(path, data)
        end
      end

      Mix.Shell.Process.info(message)
    end

    @impl Mix.Shell
    defdelegate error(message), to: Mix.Shell.Process
    @impl Mix.Shell
    defdelegate print_app(), to: Mix.Shell.Process
    @impl Mix.Shell
    defdelegate prompt(message), to: Mix.Shell.Process
    @impl Mix.Shell
    defdelegate yes?(message), to: Mix.Shell.Process
    @impl Mix.Shell
    defdelegate yes?(message, options), to: Mix.Shell.Process
    @impl Mix.Shell
    defdelegate cmd(command), to: Mix.Shell.Process
    @impl Mix.Shell
    defdelegate cmd(command, options), to: Mix.Shell.Process
  end

  # A run refused after another process wrote `files` into the output directory during it: what
  # is left there.
  defp refused_meanwhile(dir, files) do
    out = Path.join(dir, "bundle")
    Process.put(:meanwhile, for({name, data} <- files, do: {Path.join(out, name), data}))
    shell = Mix.shell()
    Mix.shell(Meanwhile)

    try do
      {message, _output} = refused_after(["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)])
      {message, out}
    after
      Mix.shell(shell)
    end
  end

  test "a graph/ another process made during the run stays, with its file", %{tmp_dir: dir} do
    clinic(:bundle_raced_graph, "#{inspect(__MODULE__)}.RacedGraphDomain", :listed)
    {message, out} = refused_meanwhile(dir, [{"graph/theirs.json", "{}"}])

    assert message == "cannot make #{out}/graph: file already exists"
    assert File.ls!(out) == ["graph"]
    assert File.ls!(Path.join(out, "graph")) == ["theirs.json"]
  end

  test "a link another process put in place of graph/ is not followed", %{tmp_dir: dir} do
    clinic(:bundle_linked_graph, "#{inspect(__MODULE__)}.LinkedGraphDomain", :featured)
    out = Path.join(dir, "bundle")
    graph = Path.join(out, "graph")
    elsewhere = Path.join(dir, "elsewhere")

    Process.put(:on_exposure, fn ->
      if match?({:ok, %File.Stat{type: :directory}}, File.lstat(graph)) do
        File.cp_r!(graph, elsewhere)
        File.rm_rf!(graph)
        File.ln_s!(elsewhere, graph)
      end
    end)

    {message, _output} = refused_after(["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)])

    assert message =~ "E4: 6 capabilities are featured"
    assert File.ls!(out) == ["graph"]
    assert length(File.ls!(elsewhere)) == 2
  end

  test "an assistant document another process wrote first stays", %{tmp_dir: dir} do
    clinic(:bundle_raced_assistant, "#{inspect(__MODULE__)}.RacedAssistantDomain", :listed)
    {message, out} = refused_meanwhile(dir, [{@assistant, "theirs"}])

    assert message =~ "#{out}/#{@assistant} is there already"
    assert File.ls!(out) == [@assistant]
    assert File.read!(Path.join(out, @assistant)) == "theirs"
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
    out = Path.join(dir, "build/release/bundle")

    assert refused(["--output-dir", out, "--ehos-yaml", bad]) =~
             "is refused, as EHOS would refuse it"

    refute File.exists?(Path.join(dir, "build"))
  end

  # The directory is made before anything is read, so the refusal of the ehos.yaml that follows
  # shows that it was made, and then removed.
  test "an output directory named with a trailing slash is made", %{tmp_dir: dir} do
    bad = Path.join(dir, "ehos.yaml")
    File.write!(bad, "schema: ehos.yaml/v1\n")

    assert refused(["--output-dir", dir <> "/build/bundle/", "--ehos-yaml", bad]) =~
             "is refused, as EHOS would refuse it"

    refute File.exists?(Path.join(dir, "build"))
  end

  test "an output directory that cannot be made leaves none of the directories above it", %{
    tmp_dir: dir
  } do
    out = Path.join(dir, "build/release/" <> String.duplicate("x", 300))

    assert refused(["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)]) ==
             "cannot make #{out}: file name too long"

    refute File.exists?(Path.join(dir, "build"))
  end

  test "its arguments are said as the manifest's are", %{tmp_dir: dir} do
    assert refused([]) == "say where the bundle goes: --output-dir <dir>"
    assert refused(["--output-dir"]) == "--output-dir needs a value"
    assert refused(["--output-dir", dir, "--output", "x"]) == "unknown options: --output"
    assert refused(["--output-dir", dir, "extra"]) == "unexpected arguments: extra"
  end

  # Two invented domains in one OTP application, loaded here so that the engine's scan finds
  # them as it finds a host's: a shop that lists a command to an assistant, and a clinic whose
  # domain features a command, which a domain may never do (E1). Compiled in a test, they skip
  # the `:ehos_contract` compiler that would refuse the clinic.
  defmodule ShopDomain do
    @moduledoc false
    use EhosContract.Domain, name: :shop, language: :en

    subdomain(:core, "Core", type: :core)
    context(:orders, "Orders", subdomain: :core)
    actor(:clerk, :human, "Clerk")
  end

  defmodule ShopOrders do
    @moduledoc false
    use EhosContract.Contract, domain: ShopDomain, context: :orders, id: "shop.orders"

    @behaviour EhosContract.Assistant

    aggregate :order, "Order" do
      identity(:order_id)
      command(:place_order, "Place an order", by: :clerk, emits: :order_placed)
      event(:order_placed, "Order placed")
    end

    @impl EhosContract.Assistant
    def exposure(%EhosContract.Assistant.Capability{name: :place_order}), do: :listed
    def exposure(_capability), do: :hidden

    @impl EhosContract.Assistant
    def guidance(_capability), do: nil

    @impl EhosContract.Assistant
    def confirm?(_capability), do: true
  end

  # The shop's stock, a read model that its contract marks for EHOS's reader; the same stock
  # without the mark, so that nothing of the shop leaves; and one marked and refused, as a
  # project that compiles without the compiler `:ehos_contract` can have it.
  defmodule ShopStock do
    @moduledoc false
    use EhosContract.Contract, domain: ShopDomain, context: :orders, id: "shop.stock"

    aggregate :shelf, "Shelf" do
      identity(:shelf_id)
      command(:count_shelf, "Count a shelf", by: :clerk, emits: :shelf_counted)
      event(:shelf_counted, "Shelf counted")
    end

    read_model :stock, "Stock",
      projects: :shelf_counted,
      table: "shop_stock",
      key: :shelf_id,
      ei: :rows do
      field(:shelf_id, {:id, :shelf}, label: "Shelf")
      field(:count, :integer, label: "Count")
    end
  end

  defmodule ShopStockUnmarked do
    @moduledoc false
    use EhosContract.Contract, domain: ShopDomain, context: :orders, id: "shop.stock"

    aggregate :shelf, "Shelf" do
      identity(:shelf_id)
      command(:count_shelf, "Count a shelf", by: :clerk, emits: :shelf_counted)
      event(:shelf_counted, "Shelf counted")
    end

    read_model :stock, "Stock",
      projects: :shelf_counted,
      table: "shop_stock",
      key: :shelf_id do
      field(:shelf_id, {:id, :shelf}, label: "Shelf")
      field(:remark, :string, label: "Remark")
    end
  end

  defmodule ShopStockRefused do
    @moduledoc false
    use EhosContract.Contract, domain: ShopDomain, context: :orders, id: "shop.stock"

    aggregate :shelf, "Shelf" do
      identity(:shelf_id)
      command(:count_shelf, "Count a shelf", by: :clerk, emits: :shelf_counted)
      event(:shelf_counted, "Shelf counted")
    end

    read_model :stock, "Stock",
      projects: :shelf_counted,
      table: "shop_stock",
      key: :shelf_id,
      ei: :rows do
      field(:shelf_id, {:id, :shelf}, label: "Shelf")
      field(:remark, :string, label: "Remark")
    end
  end

  # Another domain of the shop's name, with no contracts: never the one a manifest is written for.
  defmodule ShopDraftDomain do
    @moduledoc false
    use EhosContract.Domain, name: :shop, language: :en

    subdomain(:core, "Core", type: :core)
    context(:orders, "Orders", subdomain: :core)
    actor(:clerk, :human, "Clerk")
  end

  defmodule ClinicDomain do
    @moduledoc false
    use EhosContract.Domain, name: :clinic, language: :en

    @behaviour EhosContract.Assistant

    subdomain(:core, "Core", type: :core)
    context(:visits, "Visits", subdomain: :core)
    actor(:nurse, :human, "Nurse")

    @impl EhosContract.Assistant
    def exposure(_capability), do: :featured

    @impl EhosContract.Assistant
    def guidance(_capability), do: nil

    @impl EhosContract.Assistant
    def confirm?(_capability), do: true
  end

  defmodule ClinicVisits do
    @moduledoc false
    use EhosContract.Contract, domain: ClinicDomain, context: :visits, id: "clinic.visits"

    aggregate :visit, "Visit" do
      identity(:visit_id)
      command(:close_visit, "Close a visit", by: :nurse, emits: :visit_closed)
      event(:visit_closed, "Visit closed")
    end
  end

  describe "a project of two domains" do
    setup do
      engine = Application.get_env(:ehos_contract, :applications)
      rig([ShopDomain, ShopOrders, ClinicDomain, ClinicVisits])

      on_exit(fn ->
        Application.put_env(:ehos_contract, :applications, engine)
        :application.unload(:bundle_rig)
        EhosContract.Registry.load!()
      end)
    end

    # #734: the clinic's contracts, and what its domain would open, stay out of the shop's bundle.
    test "sends only the documents of the domain its manifest names", %{tmp_dir: dir} do
      out = Path.join(dir, "bundle")

      capture_io(fn ->
        Task.run(["--output-dir", out, "--ehos-yaml", application(dir, "shop")])
      end)

      assert File.ls!(Path.join(out, "graph")) |> Enum.sort() ==
               ["contract.shop.orders.json", "domain.#{inspect(ShopDomain)}.json"]

      # On one line: EHOS bounds each graph document at 1 MiB of its bytes.
      graph = File.read!(Path.join(out, "graph/contract.shop.orders.json"))
      assert graph == Graph.Document.encode(Graph.Document.contract(ShopOrders)) <> "\n"
      refute graph |> String.trim_trailing("\n") |> String.contains?("\n")

      assert File.read!(Path.join(out, @assistant)) ==
               Assistant.Document.encode(Assistant.Document.build([ShopOrders], []), pretty: true) <>
                 "\n"
    end

    # ehos.yaml names no application, so the manifest takes the one domain with contracts; the
    # contractless domain of the same name stays out, whichever the registry lists first.
    test "takes the domain the manifest was written for, not another of its name", %{
      tmp_dir: dir
    } do
      for modules <- [
            [ShopDraftDomain, ShopDomain, ShopOrders],
            [ShopDomain, ShopDraftDomain, ShopOrders]
          ] do
        rig(modules)
        out = Path.join(dir, "bundle-#{System.unique_integer([:positive])}")
        capture_io(fn -> Task.run(["--output-dir", out, "--ehos-yaml", ehos_yaml(dir)]) end)

        assert File.ls!(Path.join(out, "graph")) |> Enum.sort() ==
                 ["contract.shop.orders.json", "domain.#{inspect(ShopDomain)}.json"]
      end
    end
  end

  describe "the export document" do
    setup do
      engine = Application.get_env(:ehos_contract, :applications)

      on_exit(fn ->
        Application.put_env(:ehos_contract, :applications, engine)
        :application.unload(:bundle_rig)
        EhosContract.Registry.load!()
      end)
    end

    defp bundle(dir, modules) do
      rig(modules)
      out = Path.join(dir, "bundle-#{System.unique_integer([:positive])}")

      output =
        capture_io(fn ->
          Task.run(["--output-dir", out, "--ehos-yaml", application(dir, "shop")])
        end)

      {out, output}
    end

    test "is in a bundle of ehos.bundle/v4 when a read model leaves: the export task's document, on one line",
         %{tmp_dir: dir} do
      {out, output} = bundle(dir, [ShopDomain, ShopOrders, ShopStock])
      assert output =~ "written: a bundle of 3 graph documents in #{out}"

      assert output =~
               "written: #{Path.join(out, @export)}; EHOS's reader may read 1 of the 1 read models " <>
                 "that the contracts mark with ei:"

      alone = Path.join(dir, "alone.json")
      capture_io(fn -> Mix.Tasks.EhosContract.EiExport.run(["--output", alone]) end)
      document = File.read!(Path.join(out, @export))
      indented = File.read!(alone)
      assert document == EiExport.Document.encode(Jason.decode!(indented)) <> "\n"
      assert indented == EiExport.Document.encode(Jason.decode!(indented), pretty: true) <> "\n"

      assert [%{"read_model" => "stock", "exportable" => true}] = Jason.decode!(document)["views"]

      text = File.read!(Path.join(out, "bundle.json"))
      index = Jason.decode!(text)
      assert index["schema"] == "ehos.bundle/v4"

      assert index["ei_export"] == %{
               "path" => @export,
               "bytes" => byte_size(document),
               "sha256" => sha256(document)
             }

      assert text =~
               ~r/\A\{\n  "schema": "ehos.bundle\/v4",\n  "manifest": .*\n  "assistant": \{.*\},\n  "ei_export": \{\n    "path": "ei_export.json",\n    "bytes": \d+,\n    "sha256": "[0-9a-f]{64}"\n  \}\n\}\n\z/s
    end

    test "is not in the bundle when no read model leaves: the index stays ehos.bundle/v3", %{
      tmp_dir: dir
    } do
      unmarked = "the contracts mark no read model with ei:, so nothing leaves for EHOS's reader"

      for {modules, why} <- [
            {[ShopDomain, ShopOrders], unmarked},
            {[ShopDomain, ShopOrders, ShopStockUnmarked], unmarked},
            {[ShopDomain, ShopOrders, ShopStockRefused],
             "EHOS's reader may read 0 of the 1 read models that the contracts mark with ei:"}
          ] do
        {out, output} = bundle(dir, modules)
        assert output =~ "no #{@export}: #{why}\n"
        refute File.exists?(Path.join(out, @export))
        index = Jason.decode!(File.read!(Path.join(out, "bundle.json")))
        assert index["schema"] == "ehos.bundle/v3"
        refute Map.has_key?(index, "ei_export")
      end
    end

    # A utility service has no contract, so its ehos.yaml writes no bundle and names no export.
    test "is never in a utility service's bundle, which is refused", %{tmp_dir: dir} do
      rig([ShopDomain, ShopOrders, ShopStock])
      out = Path.join(dir, "bundle")
      path = Path.join(dir, "service.ehos.yaml")

      File.write!(
        path,
        String.replace(
          @ehos_yaml,
          "schema: ehos.yaml/v1\n",
          "schema: ehos.yaml/v8\nkind: service\napplication: shop\n"
        )
      )

      assert refused(["--output-dir", out, "--ehos-yaml", path]) =~ "kind: service"
      refute File.exists?(out)
    end
  end

  defp rig(modules) do
    :application.unload(:bundle_rig)

    :ok =
      :application.load(
        {:application, :bundle_rig,
         [description: ~c"rig", vsn: ~c"0", modules: modules, registered: [], applications: []]}
      )

    Application.put_env(:ehos_contract, :applications, [:bundle_rig])
  end

  defp application(dir, name) do
    path = Path.join(dir, "#{name}.ehos.yaml")

    File.write!(
      path,
      String.replace(
        @ehos_yaml,
        "schema: ehos.yaml/v1\n",
        "schema: ehos.yaml/v1\napplication: #{name}\n"
      )
    )

    path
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

    test "is ehos.bundle/v4 when it names an export document, last", %{tmp_dir: dir} do
      written(dir)
      File.write!(Path.join(dir, @export), ~s({"schema":"ehos.ei_export/v1"}\n))

      assert {:ok, index} = Bundle.index(dir, "ehos.manifest.json", [], @assistant, @export)
      assert Enum.map(index.values, &elem(&1, 0)) == ~w(schema manifest graph assistant ei_export)

      assert %{"schema" => "ehos.bundle/v4", "ei_export" => export} =
               Jason.decode!(Jason.encode!(index))

      assert export == %{
               "path" => @export,
               "bytes" => 31,
               "sha256" => sha256(~s({"schema":"ehos.ei_export/v1"}\n))
             }

      assert {:ok, index} = Bundle.index(dir, "ehos.manifest.json", [], @assistant, nil)
      assert Jason.decode!(Jason.encode!(index))["schema"] == "ehos.bundle/v3"
    end

    test "keeps the export document to 1 MiB", %{tmp_dir: dir} do
      written(dir)
      File.write!(Path.join(dir, @export), String.duplicate(" ", 1_048_577))

      assert Bundle.index(dir, "ehos.manifest.json", [], @assistant, @export) ==
               {:error, ["ei_export.json is larger than the 1048576 bytes EHOS reads"]}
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
      document = File.read!(Bundle.schema_file("ehos.bundle/v3"))

      assert sha256(document) ==
               "36b81e621d5f88a6e30386982e77ec63ff37c91eb57c47f6dda5eaf6fb54a70e"

      assert Jason.decode!(document)["title"] == "ehos.bundle/v3"
    end

    # EHOS's ehos.bundle/v4 is v3 and the export document. Its rules are written here in words
    # of this package's own; a rule that differs from v3's in anything but the export fails.
    test "of ehos.bundle/v4 has v3's rules, and the export document" do
      [v3, v4] = for version <- ~w(ehos.bundle/v3 ehos.bundle/v4), do: rules(version)

      assert {%{"path" => %{"const" => "ei_export.json"}}, ["path", "bytes", "sha256"]} ==
               {v4["$defs"]["ei_export"]["properties"]
                |> Map.new(fn {key, value} -> {key, Map.take(value, ["const"])} end)
                |> Map.take(["path"]), v4["$defs"]["ei_export"]["required"]}

      assert v4["properties"]["schema"] == %{"const" => "ehos.bundle/v4"}

      assert %{
               v4
               | "properties" => Map.drop(v4["properties"], ["ei_export", "schema"]),
                 "$defs" => Map.delete(v4["$defs"], "ei_export")
             } ==
               %{v3 | "properties" => Map.delete(v3["properties"], "schema")}

      assert Bundle.versions() == ~w(ehos.bundle/v3 ehos.bundle/v4)
      # As before for an application whose contracts mark no read model.
      assert Bundle.version() == "ehos.bundle/v3"
      assert Bundle.schema_file() == Bundle.schema_file("ehos.bundle/v3")
    end
  end

  # A schema without its words: what it takes and refuses.
  defp rules(version) do
    version
    |> Bundle.schema_file()
    |> File.read!()
    |> Jason.decode!()
    |> Map.delete("title")
    |> without_words()
  end

  defp without_words(%{} = map),
    do: for({key, value} <- map, key != "description", into: %{}, do: {key, without_words(value)})

  defp without_words(list) when is_list(list), do: Enum.map(list, &without_words/1)
  defp without_words(value), do: value
end
