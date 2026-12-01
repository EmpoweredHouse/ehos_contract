defmodule EhosContract.CheckAssistantTest do
  @moduledoc """
  #718: `mix ehos_contract.check` says when an application opens nothing to an AI
  assistant: one notice, with the count of the capabilities a person can use, when
  neither any contract nor any domain declares `@behaviour EhosContract.Assistant`.
  """

  use EhosContract.DslCase, async: false

  alias EhosContract.Check

  @plain EhosContract.Fixtures.AssistCheckPlain
  @opening EhosContract.Fixtures.AssistCheckOpening
  @visits EhosContract.Fixtures.AssistCheckVisits
  @rooms EhosContract.Fixtures.AssistCheckRooms
  @opened EhosContract.Fixtures.AssistCheckOpened
  @defaults EhosContract.Fixtures.AssistCheckDefaults
  @machines EhosContract.Fixtures.AssistCheckMachines

  setup_all do
    compile(domain(@plain, :assist_plain, ""), "assist_check_plain.ex")

    compile(
      domain(@opening, :assist_opening, """
      @behaviour EhosContract.Assistant

      @impl EhosContract.Assistant
      def exposure(_capability), do: :hidden
      """),
      "assist_check_opening.ex"
    )

    # Two commands and a query a person can use, and none opened.
    compile(
      """
      defmodule #{inspect(@visits)} do
        use EhosContract.Contract, domain: #{inspect(@plain)}, context: :visits, id: "assist_plain.visits"

        aggregate :visit, "Visit" do
          identity :visit_id
          command :book_visit, "Book a visit", by: :reception, emits: :visit_booked
          command :cancel_visit, "Cancel a visit", by: :reception, emits: :visit_cancelled
          event :visit_booked, "Visit booked"
          event :visit_cancelled, "Visit cancelled"
        end

        read_model :visits, "Visits", projects: :visit_booked do
          field :visit_id, :id
        end

        query :visits, "Visits", reads: :visits, by: :reception
      end
      """,
      "assist_check_visits.ex"
    )

    compile(
      """
      defmodule #{inspect(@rooms)} do
        use EhosContract.Contract, domain: #{inspect(@plain)}, context: :visits, id: "assist_plain.rooms"

        aggregate :room, "Room" do
          identity :room_id
          command :prepare_room, "Prepare a room", by: :reception, emits: :room_prepared
          event :room_prepared, "Room prepared"
        end
      end
      """,
      "assist_check_rooms.ex"
    )

    # The same domain, and a contract that declares the behaviour and hides everything.
    compile(
      """
      defmodule #{inspect(@opened)} do
        use EhosContract.Contract, domain: #{inspect(@plain)}, context: :visits, id: "assist_plain.opened"

        @behaviour EhosContract.Assistant

        aggregate :desk, "Desk" do
          identity :desk_id
          command :open_desk, "Open a desk", by: :reception, emits: :desk_opened
          event :desk_opened, "Desk opened"
        end

        @impl EhosContract.Assistant
        def exposure(_capability), do: :hidden
      end
      """,
      "assist_check_opened.ex"
    )

    # A domain that declares the behaviour, and a contract that does not.
    compile(
      """
      defmodule #{inspect(@defaults)} do
        use EhosContract.Contract, domain: #{inspect(@opening)}, context: :visits, id: "assist_opening.defaults"

        aggregate :visit, "Visit" do
          identity :visit_id
          command :book_visit, "Book a visit", by: :reception, emits: :visit_booked
          event :visit_booked, "Visit booked"
        end
      end
      """,
      "assist_check_defaults.ex"
    )

    # Only the application's own code issues its command: no capability a person can use.
    compile(
      """
      defmodule #{inspect(@machines)} do
        use EhosContract.Contract, domain: #{inspect(@plain)}, context: :visits, id: "assist_plain.machines"

        aggregate :reminder, "Reminder" do
          identity :reminder_id
          command :send_reminder, "Send a reminder", by: :scheduler, emits: :reminder_sent
          event :reminder_sent, "Reminder sent"
        end
      end
      """,
      "assist_check_machines.ex"
    )

    :ok
  end

  defp domain(module, name, body) do
    """
    defmodule #{inspect(module)} do
      use EhosContract.Domain, name: #{inspect(name)}, language: :en

      context :visits, "Visits", subdomain: :core
      actor :reception, :human, "Reception"
      actor :scheduler, :system, "Scheduler"

      subdomain :core, "Core", type: :core

    #{body}
    end
    """
  end

  defp findings(contracts),
    do: for(f <- Check.assistant_findings(contracts), do: {f.level, f.rule, f.message})

  test "an application that opens nothing gets one notice, with the count of every contract's capabilities" do
    assert [{:info, "capabilities-without-assistant", message}] = findings([@visits, @rooms])

    assert message ==
             "4 capabilities that a person can use are hidden from an AI assistant, because no " <>
               "contract and no domain implements `EhosContract.Assistant`. To open one, see " <>
               "\"Open a capability to an AI assistant\" in docs/contract.md"
  end

  test "one capability is counted in the singular" do
    assert [{:info, _, "1 capability that a person can use is hidden " <> _}] = findings([@rooms])
  end

  test "a contract that declares the behaviour keeps the notice away, though it hides everything" do
    assert findings([@visits, @rooms, @opened]) == []
  end

  test "a domain that declares the behaviour keeps the notice away" do
    assert findings([@visits, @defaults]) == []
  end

  test "an application with no capability a person can use gets no notice" do
    assert findings([@machines]) == []
    assert findings([]) == []
  end

  test "a contract whose domain is not compiled is left out, not a crash" do
    model =
      compile_contract("AssistCheckNoDomain", """
      aggregate :visit, "Visit" do
        identity :visit_id
        command :book_visit, "Book a visit", by: :reception, emits: :visit_booked
        event :visit_booked, "Visit booked"
      end
      """)

    assert findings([model.module]) == []
    assert [{:info, _, "1 capability " <> _}] = findings([model.module, @rooms])
  end

  test "a contract that declares the behaviour keeps the notice away, though its domain is not compiled" do
    model =
      compile_contract("AssistCheckOpenedNoDomain", """
      @behaviour EhosContract.Assistant

      aggregate :visit, "Visit" do
        identity :visit_id
        command :book_visit, "Book a visit", by: :reception, emits: :visit_booked
        event :visit_booked, "Visit booked"
      end
      """)

    assert findings([model.module, @rooms]) == []
  end

  test "a contract listed twice is counted once" do
    assert [{:info, _, "1 capability " <> _}] = findings([@rooms, @rooms])
  end
end
