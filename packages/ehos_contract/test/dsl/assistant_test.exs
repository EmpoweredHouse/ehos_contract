defmodule EhosContract.AssistantTest do
  @moduledoc """
  #713: **what a contract and its domain open to an assistant** (`EhosContract.Assistant`).
  Each callback is decided on its own, the contract's answer first; a domain never
  features; a capability confirms when either says so. Each case runs for a command and
  for a recorded event. The refusals, E1–E4, stand at the capability's declaration.
  """

  use EhosContract.DslCase, async: false

  alias EhosContract.Assistant.Document

  @fixtures EhosContract.Fixtures
  @domain EhosContract.Fixtures.AssistClinic
  @plain EhosContract.Fixtures.AssistPlainClinic

  setup_all do
    compile(
      """
      defmodule #{inspect(@domain)} do
        use EhosContract.Domain, name: :assist, language: :en

        @behaviour EhosContract.Assistant

        alias EhosContract.Assistant.Capability

        context :settlement, "Settlement", subdomain: :core
        actor :reception, :human, "Reception"
        actor :clock, :system, "Clock"

        subdomain :core, "Core", type: :core

        @impl EhosContract.Assistant
        def exposure(%Capability{name: name}) when name in [:listed_c, :listed_r], do: :listed
        def exposure(%Capability{name: name}) when name in [:featured_c, :featured_r], do: :featured
        def exposure(%Capability{name: name}) when name in [:wrong_c], do: :shown
        def exposure(%Capability{kind: :query}), do: :listed
        def exposure(_capability), do: :hidden

        @impl EhosContract.Assistant
        def guidance(%Capability{name: :long_c}), do: String.duplicate("a", 1001)
        def guidance(%Capability{name: :blank_c}), do: "  "
        # 600 letters, each an "a" and a combining ogonek: 1,200 code points.
        def guidance(%Capability{name: :decomposed_c}), do: String.duplicate("a\u0328", 600)
        def guidance(%Capability{name: :raising_c}), do: raise("no guidance here")
        def guidance(_capability), do: "From the domain."

        @impl EhosContract.Assistant
        def confirm?(%Capability{name: name}) when name in [:confirmed_c, :confirmed_r],
          do: true

        def confirm?(_capability), do: false
      end
      """,
      "assist_clinic.ex"
    )

    compile(
      """
      defmodule #{inspect(@plain)} do
        use EhosContract.Domain, name: :plain, language: :en

        context :settlement, "Settlement", subdomain: :core
        actor :reception, :human, "Reception"

        subdomain :core, "Core", type: :core
      end
      """,
      "assist_plain_clinic.ex"
    )

    :ok
  end

  # A contract of one aggregate with a command `<name>_c` at line 7 and an event
  # `<name>_r` the reception records at line 9, and `callbacks` written in its module.
  defp contract(module, name, callbacks, opts \\ []) do
    domain = Keyword.get(opts, :domain, @domain)
    prefix = if domain == @plain, do: "plain", else: "assist"

    source = """
    defmodule #{inspect(Module.concat(@fixtures, module))} do
      use EhosContract.Contract, domain: #{inspect(domain)}, context: :settlement, id: "#{prefix}.#{Macro.underscore(module)}"
      @behaviour EhosContract.Assistant

      aggregate :visit, "Visit" do
        identity :visit_id
        command :#{name}_c, "Command", by: :reception, emits: :done
        event :done, "Done"
        event :#{name}_r, "Recorded", recorded_by: :reception
      end

    #{callbacks}
    end
    """

    {"#{Macro.underscore(module)}.ex", source}
  end

  defp open(sources) do
    modules =
      for {file, source} <- sources,
          {module, _binary} <- compile(source, file),
          function_exported?(module, :__ehos_contract_model__, 0),
          do: module

    Document.build(modules, [])["capabilities"]
    |> Map.new(&{&1["name"], Map.take(&1, ~w(exposure opened_by confirm guidance))})
  end

  describe "how a contract's and its domain's answers combine" do
    test "a capability the contract opens and its domain hides is open" do
      assert open([
               contract("AssistOpens", "opened", """
               def exposure(%EhosContract.Assistant.Capability{name: name}) when name in [:opened_c, :opened_r], do: :listed
               """)
             ]) == %{
               "opened_c" => %{
                 "exposure" => "listed",
                 "opened_by" => "contract",
                 "confirm" => false,
                 "guidance" => "From the domain."
               },
               "opened_r" => %{
                 "exposure" => "listed",
                 "opened_by" => "contract",
                 "confirm" => false,
                 "guidance" => "From the domain."
               }
             }
    end

    test "a capability its domain lists and the contract hides is hidden" do
      assert open([contract("AssistHides", "listed", "def exposure(_capability), do: :hidden")]) ==
               %{}
    end

    test "a capability its domain lists is open, opened by the domain" do
      assert open([contract("AssistDefaults", "listed", "")]) == %{
               "listed_c" => %{
                 "exposure" => "listed",
                 "opened_by" => "domain",
                 "confirm" => false,
                 "guidance" => "From the domain."
               },
               "listed_r" => %{
                 "exposure" => "listed",
                 "opened_by" => "domain",
                 "confirm" => false,
                 "guidance" => "From the domain."
               }
             }
    end

    test "a capability neither opens is hidden" do
      assert open([contract("AssistNeither", "neither", "")]) == %{}
      assert open([contract("AssistNone", "none", "", domain: @plain)]) == %{}
    end

    test "a contract's confirm? false does not undo its domain's true" do
      callbacks = """
      def exposure(_capability), do: :listed
      def confirm?(_capability), do: false
      """

      assert open([contract("AssistConfirms", "confirmed", callbacks)]) == %{
               "confirmed_c" => %{
                 "exposure" => "listed",
                 "opened_by" => "contract",
                 "confirm" => true,
                 "guidance" => "From the domain."
               },
               "confirmed_r" => %{
                 "exposure" => "listed",
                 "opened_by" => "contract",
                 "confirm" => true,
                 "guidance" => "From the domain."
               }
             }
    end

    test "a contract's confirm? true confirms where its domain says false" do
      callbacks = """
      def exposure(_capability), do: :listed
      def confirm?(_capability), do: true
      """

      capabilities = open([contract("AssistAsks", "asked", callbacks)])

      assert capabilities["asked_c"]["confirm"] == true
      assert capabilities["asked_r"]["confirm"] == true
    end

    test "a contract's guidance replaces its domain's, nil included" do
      callbacks = """
      def exposure(_capability), do: :featured
      def guidance(%EhosContract.Assistant.Capability{kind: :command}), do: "From the contract."
      def guidance(_capability), do: nil
      """

      capabilities = open([contract("AssistGuides", "guided", callbacks)])

      assert capabilities["guided_c"]["guidance"] == "From the contract."
      assert capabilities["guided_r"]["guidance"] == nil
      assert capabilities["guided_c"]["exposure"] == "featured"
    end

    test "a function named like a callback in a module that does not declare the behaviour is not asked" do
      {file, source} = contract("AssistUndeclared", "undeclared", "")

      source =
        source
        |> String.replace("  @behaviour EhosContract.Assistant\n", "")
        |> String.replace("\nend\n", "\n  def exposure(_capability), do: :featured\nend\n")

      # The rewrite took: a function of the callback's name, and no declaration.
      assert source =~ "def exposure"
      refute source =~ "@behaviour"

      assert open([contract("AssistNeitherAgain", "neither_again", ""), {file, source}]) == %{}
    end
  end

  describe "who is asked" do
    # One test, which the document, the compiler and the check's notice share (#719).
    test "a module is asked only if it declares the behaviour and is compiled" do
      alias EhosContract.Assistant.Decision

      {file, source} = contract("AssistDeclares", "declares", "")
      compile(source, file)

      undeclared =
        source
        |> String.replace("AssistDeclares", "AssistUndeclaredToo")
        |> String.replace("declares", "undeclared_too")
        |> String.replace("  @behaviour EhosContract.Assistant\n", "")
        |> String.replace("\nend\n", "\n  def exposure(_capability), do: :listed\nend\n")

      # The rewrite took: a function of the callback's name, and no declaration.
      assert undeclared =~ "def exposure"
      refute undeclared =~ "@behaviour"

      compile(undeclared, "assist_undeclared_too.ex")

      assert Decision.declares?(Module.concat(@fixtures, "AssistDeclares"))
      assert Decision.declares?(@domain)
      refute Decision.declares?(Module.concat(@fixtures, "AssistUndeclaredToo"))
      refute Decision.declares?(@plain)
      refute Decision.declares?(Module.concat(@fixtures, "AssistNeverCompiled"))
      refute Decision.declares?("not a module")
    end
  end

  describe "only what a person may do is asked about" do
    # A command only the application's own code issues has no capability, so a contract that
    # features everything opens it to no assistant, and it does not count towards the five.
    test "a command only the system issues stays closed, whatever the contract answers" do
      featured = "def exposure(_capability), do: :featured"

      system = """
      defmodule #{inspect(@fixtures)}.AssistSystem do
        use EhosContract.Contract, domain: #{inspect(@domain)}, context: :settlement, id: "assist.assist_system"
        @behaviour EhosContract.Assistant

        aggregate :visit, "Visit" do
          identity :visit_id
          command :by_person_c, "Command", by: :reception, emits: :done
          command :by_clock_c, "Command", by: :clock, emits: :done
          event :done, "Done"
        end

        #{featured}
      end
      """

      sources = [
        contract("AssistSystemA", "system_a", featured),
        contract("AssistSystemB", "system_b", featured),
        {"assist_system.ex", system}
      ]

      assert links(sources) == []

      # The modules `links/1` compiled, not compiled again.
      opened =
        ~w(AssistSystemA AssistSystemB AssistSystem)
        |> Enum.map(&Module.concat(@fixtures, &1))
        |> Document.build([])
        |> Map.fetch!("capabilities")
        |> Enum.map(& &1["name"])
        |> Enum.sort()

      assert opened == ~w(by_person_c system_a_c system_a_r system_b_c system_b_r)
    end
  end

  describe "the document of a project the compiler did not check" do
    test "is refused for what the compiler refuses, with each answer's code" do
      featured = "def exposure(_capability), do: :featured"

      modules =
        for {file, source} <- [
              contract("AssistBuildA", "build_a", featured),
              contract("AssistBuildB", "build_b", featured),
              contract("AssistBuildC", "build_c", featured)
            ],
            {module, _binary} <- compile(source, file),
            function_exported?(module, :__ehos_contract_model__, 0),
            do: module

      error = assert_raise ArgumentError, fn -> Document.build(modules, []) end
      assert error.message =~ "E4: 6 capabilities are featured (assist.build_a_c, "

      # Two contracts the compiler never saw together, as two configured applications are,
      # declare one capability: the name the platform grants it by would mean two things.
      twice =
        for name <- ["AssistTwiceA", "AssistTwiceB", "AssistTwiceC"],
            {file, source} = contract(name, "twice", "def exposure(_capability), do: :listed"),
            {module, _binary} <- compile(source, file),
            function_exported?(module, :__ehos_contract_model__, 0),
            do: module

      error = assert_raise ArgumentError, fn -> Document.build(twice, []) end

      assert error.message =~
               "D14: the capability assist.twice_c is declared by #{inspect(@fixtures)}.AssistTwiceA, " <>
                 "#{inspect(@fixtures)}.AssistTwiceB and #{inspect(@fixtures)}.AssistTwiceC"

      # One module reached twice, as an application listed twice in the configuration brings
      # it, is one contract: the registry says so, and so does the document.
      [once | _] = twice
      assert Document.build([once, once], []) == Document.build([once], [])

      {file, source} = contract("AssistBuildD", "featured", "")
      compile(source, file)
      module = Module.concat(@fixtures, "AssistBuildD")

      error = assert_raise ArgumentError, fn -> Document.build([module], []) end

      assert error.message =~
               "#{inspect(module)} cannot be opened to an assistant:\n  E1: the domain " <>
                 "#{inspect(@domain)} answers :featured from exposure/1 for command :featured_c"
    end
  end

  describe "E1: a domain never features a capability" do
    test "a domain's :featured, for a command and for a recording" do
      violations = links([contract("AssistFeatured", "featured", "")])

      assert assert_linked(
               violations,
               "E1: the domain #{inspect(@domain)} answers :featured from exposure/1 for " <>
                 "command :featured_c",
               "assist_featured.ex",
               7
             ) =~ "only the contract features a capability"

      assert assert_linked(
               violations,
               "E1: the domain #{inspect(@domain)} answers :featured from exposure/1 for " <>
                 "recorded event :featured_r",
               "assist_featured.ex",
               9
             )

      assert length(violations) == 2
    end

    test "control: a contract features what its domain would" do
      assert links([
               contract(
                 "AssistFeaturedHere",
                 "featured",
                 "def exposure(_capability), do: :featured"
               )
             ]) == []
    end
  end

  describe "E2: a callback answers what it may" do
    test "an answer a callback may not give, and one that raises" do
      violations =
        links([
          contract("AssistWrong", "wrong", ""),
          contract("AssistRaising", "raising", "def exposure(_capability), do: :listed"),
          contract("AssistNotBoolean", "not_boolean", "def confirm?(_capability), do: :yes")
        ])

      assert assert_linked(
               violations,
               "E2: #{inspect(@domain)}.exposure/1 answers :shown for command :wrong_c",
               "assist_wrong.ex",
               7
             ) =~ "it answers :hidden, :listed or :featured"

      assert assert_linked(
               violations,
               "E2: #{inspect(@domain)}.guidance/1 raises for command :raising_c",
               "assist_raising.ex",
               7
             ) =~ "no guidance here"

      assert assert_linked(
               violations,
               "E2: #{inspect(@fixtures)}.AssistNotBoolean.confirm?/1 answers :yes for " <>
                 "command :not_boolean_c",
               "assist_not_boolean.ex",
               7
             ) =~ "it answers true or false"

      # confirm? is asked for the recording too.
      assert Enum.count(violations, &(&1.message =~ "AssistNotBoolean.confirm?/1")) == 2
      assert length(violations) == 4
    end
  end

  describe "E3: guidance an assistant takes" do
    test "guidance longer than 1,000 characters, and blank guidance" do
      violations =
        links([
          contract("AssistLong", "long", ""),
          contract("AssistBlank", "blank", "")
        ])

      assert assert_linked(
               violations,
               "E3: #{inspect(@domain)} answers guidance of 1001 characters for command :long_c",
               "assist_long.ex",
               7
             ) =~ "an assistant takes at most 1000"

      assert assert_linked(
               violations,
               "E3: #{inspect(@domain)} answers blank guidance for command :blank_c",
               "assist_blank.ex",
               7
             ) =~ "answer nil for none"

      assert length(violations) == 2
    end
  end

  describe "E3: guidance is counted as JSON Schema counts it" do
    # JSON Schema's `maxLength` counts code points, and a letter written with a combining mark is
    # two of them: guidance counted in graphemes would pass here and fail the document's schema.
    test "guidance of 600 letters in 1,200 code points" do
      violations = links([contract("AssistDecomposed", "decomposed", "")])

      assert assert_linked(
               violations,
               "E3: #{inspect(@domain)} answers guidance of 1200 characters for " <>
                 "command :decomposed_c",
               "assist_decomposed.ex",
               7
             ) =~ "an assistant takes at most 1000"
    end
  end

  describe "E4: an application features at most five capabilities" do
    test "a sixth featured capability" do
      featured = "def exposure(_capability), do: :featured"

      violations =
        links([
          contract("AssistSixA", "six_a", featured),
          contract("AssistSixB", "six_b", featured),
          contract("AssistSixC", "six_c", featured)
        ])

      assert assert_linked(
               violations,
               "E4: assist.six_c_r of #{inspect(@fixtures)}.AssistSixC is featured capability " <>
                 "6 of 6",
               "assist_six_c.ex",
               9
             ) =~ "an application features at most 5, and lists the rest"

      assert length(violations) == 1
    end

    test "control: five featured capabilities" do
      featured =
        "def exposure(%EhosContract.Assistant.Capability{kind: :command}), do: :featured\n" <>
          "def exposure(_capability), do: :listed"

      assert links([
               contract("AssistFiveA", "five_a", featured),
               contract("AssistFiveB", "five_b", featured),
               contract("AssistFiveC", "five_c", featured),
               contract("AssistFiveD", "five_d", featured),
               contract("AssistFiveE", "five_e", featured)
             ]) == []
    end
  end
end
