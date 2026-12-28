defmodule EhosContract.GraphRenderer.BusinessDiffTest do
  # What changed for the business between two sets of an application's documents (#807): each
  # kind of change gives its line, and a document's shape, version or code gives none.
  use ExUnit.Case, async: true

  alias EhosContract.GraphRenderer.Business
  alias EhosContract.GraphRenderer.BusinessFixtures, as: Workshop

  @budget [rules: 60, bytes: 24_000]
  @golden Path.expand("fixtures/business/workshop.diff.md", __DIR__)
  @jobs "workshop.jobs"
  @job "unit:workshop.jobs:job"
  @start "command:workshop.jobs:start_repair"
  @once "invariant:workshop.jobs:unit:job:booked_once"
  @repairs "context:Workshop.Domain:repairs"
  @parts "context:Workshop.Domain:parts"

  defp diff(before, after_documents), do: Business.diff(before, after_documents, @budget)

  defp text(parts), do: Enum.map_join(parts, "\n", & &1.markdown)

  # The lines of change, without the headers, the section headings and the words a part uses,
  # which are always its end.
  defp changes(parts) do
    for part <- parts,
        [changed | _words] = String.split(part.markdown, "\n## Words used here\n"),
        line <- String.split(changed, "\n"),
        String.starts_with?(line, ["- ", "  - "]),
        do: line
  end

  # What is told as dropped, and in which scope. A context that is gone has a line of its own.
  defp gone(parts) do
    for part <- parts,
        "- " <> text = line <- changes([part]),
        [noun, _name] <- [String.split(text, ~r/ dropped( \(.+\))?: /)],
        noun != "Context",
        do: {part.heading, noun, line}
  end

  defp docs, do: Workshop.documents()

  defp put_node(documents, id, key, value),
    do: Workshop.update_node(documents, id, &Map.put(&1, key, value))

  defp add(documents, section, group, entry, contract \\ @jobs) do
    Workshop.update(
      documents,
      "contract",
      contract,
      &update_in(&1, [section, group], fn list -> list ++ [entry] end)
    )
  end

  defp drop(documents, section, group, fun) do
    Workshop.update(
      documents,
      "contract",
      @jobs,
      &update_in(&1, [section, group], fn list -> Enum.reject(list, fun) end)
    )
  end

  # `contract` goes to the context `to`, and the context `from` is gone.
  defp merge(documents, contract, from, to) do
    documents
    |> put_node("contract:" <> contract, "context", to)
    |> Workshop.update("domain", nil, fn domain ->
      update_in(domain, ["nodes", "context"], &Enum.reject(&1, fn c -> c["id"] == from end))
    end)
  end

  defp relation(type, from, to),
    do: %{"id" => "#{type}:#{from}:#{to}", "from" => from, "to" => to}

  defp node(id, label, extra),
    do:
      Map.merge(
        %{
          "id" => id,
          "name" => id |> String.split(":") |> List.last(),
          "label" => label,
          "source" => nil
        },
        extra
      )

  describe "nothing changed for the business" do
    test "a set against itself" do
      assert diff(docs(), docs()) == []

      for {_domain, documents} <- Workshop.engine_sets(),
          do: assert(diff(documents, documents) == [])
    end

    test "a version, a digest, a source, a field's name or type, delivery, the order of documents" do
      restyled =
        docs()
        |> Enum.map(&Map.merge(&1, %{"version" => "v9", "digest" => "d9"}))
        |> Workshop.rename("job_id", "bike_job_id")
        |> Enum.map(fn doc ->
          update_in(doc["nodes"], fn nodes ->
            Map.new(nodes, fn {kind, list} ->
              {kind,
               Enum.map(list, fn node ->
                 node
                 |> Map.replace("source", "Another brief")
                 |> Map.replace("delivery", "at_least_once")
                 |> Map.replace("fields", [
                   %{"name" => "x", "label" => nil, "type" => "integer", "required" => false}
                 ])
               end)}
            end)
          end)
        end)
        |> Enum.reverse()

      assert diff(docs(), restyled) == []
    end

    test "ids renamed in code, with the same words: a command, a unit, a context, a process" do
      assert diff(docs(), Workshop.rename(docs(), "book_job", "book_bike")) == []
      assert diff(docs(), Workshop.rename(docs(), "start_repair", "begin_repair")) == []
      assert diff(docs(), Workshop.rename(docs(), @job, "unit:workshop.jobs:bike_job")) == []

      assert diff(
               docs(),
               Workshop.rename(docs(), "Workshop.Domain:repairs", "Workshop.Domain:workshop")
             ) == []

      assert diff(docs(), Workshop.rename(docs(), "workshop.repair", "workshop.bike_repair")) ==
               []

      # A question and its rule at once.
      question = Workshop.rename(docs(), "open_jobs", "jobs_now")
      assert diff(docs(), Workshop.rename(question, "not_returned", "still_here")) == []
    end

    test "a contract renamed in code, but for its calculations, which its name is a part of" do
      assert changes(diff(docs(), Workshop.rename(docs(), @jobs, "workshop.bikes"))) == [
               "- New calculation (Repair time): **Estimate a repair**",
               "  - Rule: Every repair takes at least 15 minutes",
               "- Calculation dropped (Repair time): Estimate a repair"
             ]
    end

    test "a domain service in either shape, and pruned in the later set" do
      assert diff(docs(), Workshop.split(docs())) == []
      assert diff(Workshop.split(docs()), docs()) == []
      assert diff(docs(), Workshop.pruned(docs())) == []
      assert diff(Workshop.split(docs()), Workshop.pruned(docs())) == []
    end

    test "a late key, a node kind, a scenario group or a document missing from the later set" do
      undescribed = Enum.map(docs(), &strip_descriptions/1)
      assert diff(docs(), undescribed) == []

      without_groups =
        Workshop.update(docs(), "contract", @jobs, fn doc ->
          doc
          |> update_in(["scenarios"], &Map.delete(&1, "record"))
          |> update_in(["nodes"], &Map.delete(&1, "query"))
        end)

      assert diff(docs(), without_groups) == []
      assert diff(docs(), Enum.reject(docs(), &(&1["contract"] == "workshop.quotes"))) == []
    end
  end

  defp strip_descriptions(doc) do
    doc
    |> Map.delete("description")
    |> update_in(["nodes"], fn nodes ->
      Map.new(nodes, fn {kind, list} -> {kind, Enum.map(list, &Map.delete(&1, "description"))} end)
    end)
  end

  describe "what was unknown and is known now is newly described, never new" do
    test "descriptions an earlier engine did not write" do
      parts = diff(Enum.map(docs(), &strip_descriptions/1), docs())
      text = text(parts)

      assert text =~
               "## Newly described\n\nThese were not in the earlier description; they need not be new."

      assert text =~
               "Decision (Job): **Book a bike in**\n  - Description: Takes a bike in for a repair"

      assert text =~ "Purpose: Takes a bike in, repairs it, and hands it back."
      refute text =~ "New "
      refute text =~ "## Decisions"

      # Also of a contract that gets another name in the code at the same time.
      renamed = Workshop.rename(docs(), @jobs, "workshop.bikes")
      described = changes(diff(Enum.map(docs(), &strip_descriptions/1), renamed))
      assert described -- changes(parts) == changes(diff(docs(), renamed))
    end

    test "but a description is new, or dropped, when another contract has one of its kind" do
      purpose = "Keeps the spare parts the workshop fits."

      silent =
        Workshop.update(docs(), "contract", "workshop.stock", &Map.delete(&1, "description"))

      assert changes(diff(silent, docs())) == ["- New purpose: #{purpose}"]
      assert changes(diff(docs(), silent)) == ["- Purpose dropped: #{purpose}"]
    end

    test "a domain service's functions a schema had pruned, and a document the set lacked" do
      text = text(diff(Workshop.pruned(docs()), docs()))
      assert text =~ "## Newly described"
      assert text =~ "Calculation (Repair time): **Estimate a repair**"
      refute text =~ "New calculation"

      text = text(diff(Enum.reject(docs(), &(&1["contract"] == "workshop.quotes")), docs()))
      assert text =~ "Rule (Quote): A quote is accepted once"
      refute text =~ "New rule"
    end
  end

  test "a process manager newly described has its name" do
    unknown =
      Workshop.update(
        docs(),
        "contract",
        @jobs,
        &update_in(&1["nodes"], fn nodes -> Map.delete(nodes, "process_manager") end)
      )

    assert ("- Process manager: **Collection chase**. " <>
              "A run starts when Job booked and ends when Bike returned") in changes(
             diff(unknown, docs())
           )
  end

  describe "each change alone gives its line" do
    test "a rule reworded, new or dropped" do
      # The rule's own line says which decisions it refuses, so no decision changes with it.
      reworded = put_node(docs(), @once, "label", "A job is booked only once")

      assert changes(diff(docs(), reworded)) == [
               "- Rule reworded (Job): A job is booked only once — was: A job is booked once"
             ]

      added =
        add(
          docs(),
          "nodes",
          "invariant",
          node("invariant:workshop.jobs:unit:job:one_bike", "A job is for one bike", %{
            "of" => @job
          })
        )

      assert changes(diff(docs(), added)) == ["- New rule (Job): A job is for one bike"]
      assert changes(diff(added, docs())) == ["- Rule dropped (Job): A job is for one bike"]
    end

    test "a decision's own rule reworded, new or dropped is a rule of its unit" do
      assigned = "constraint:workshop.jobs:command:start_repair:mechanic_assigned"
      reworded = put_node(docs(), assigned, "label", "A mechanic is named")

      assert changes(diff(docs(), reworded)) == [
               "- Rule reworded (Job): A mechanic is named — was: A mechanic is assigned"
             ]

      without =
        docs()
        |> drop("nodes", "constraint", &(&1["id"] == assigned))
        |> drop("relations", "refused_on", &(&1["to"] == assigned))

      assert changes(diff(without, docs())) == [
               "- New rule (Job): A mechanic is assigned",
               "  - Refuses: Start the repair."
             ]

      assert changes(diff(docs(), without)) == ["- Rule dropped (Job): A mechanic is assigned"]
    end

    test "each line about a rule or a promise counts as a rule, and none about a decision" do
      without = drop(docs(), "relations", "refused_on", &(&1["to"] == @once))
      [part] = diff(without, docs())

      assert changes([part]) == [
               "- Rule changed (Job): **A job is booked once**",
               "  - Refuses, now also: Book a bike in; Start the repair"
             ]

      assert part.rules == 1

      no_promise =
        Workshop.update(docs(), "process", "workshop.repair", fn doc ->
          put_in(doc, ["nodes", "promise"], [])
        end)

      assert [%{rules: 1}] = diff(no_promise, docs())
      assert [%{rules: 1}] = diff(docs(), no_promise)

      decided =
        add(
          docs(),
          "relations",
          "may_issue",
          relation("may_issue", "actor:Workshop.Domain:customer", @start)
        )

      assert [%{rules: 0}] = diff(docs(), decided)
    end

    test "a decision new or dropped" do
      added =
        add(
          docs(),
          "nodes",
          "command",
          node("command:workshop.jobs:inspect", "Inspect the bike", %{
            "unit" => @job,
            "fields" => []
          })
        )

      assert changes(diff(docs(), added)) == ["- New decision (Job): **Inspect the bike**"]
      assert changes(diff(added, docs())) == ["- Decision dropped (Job): Inspect the bike"]
    end

    test "who decides, the statuses, the refusals and what a decision records" do
      decided =
        add(
          docs(),
          "relations",
          "may_issue",
          relation("may_issue", "actor:Workshop.Domain:customer", @start)
        )

      assert changes(diff(docs(), decided)) == [
               "- Decision changed (Job): **Start the repair**",
               "  - Decided by, now also: Customer"
             ]

      anywhere = drop(docs(), "relations", "allowed_in", &(&1["from"] == @start))

      assert changes(diff(docs(), anywhere)) == [
               "- Decision changed (Job): **Start the repair**",
               "  - Only while, no longer: Booked"
             ]

      refused =
        drop(docs(), "relations", "refused_on", &(&1["from"] == @start and &1["to"] == @once))

      assert changes(diff(refused, docs())) == [
               "- Rule changed (Job): **A job is booked once**",
               "  - Refuses, now also: Start the repair"
             ]

      records =
        add(
          docs(),
          "relations",
          "emits",
          relation("emits", @start, "event:workshop.jobs:note_added")
        )

      assert changes(diff(docs(), records)) == [
               "- Decision changed (Job): **Start the repair**",
               "  - Records, now also: Note added"
             ]
    end

    test "the last decision that names who may make it no longer does" do
      unnamed =
        Workshop.update_node(
          docs(),
          "command:workshop.jobs:book_job",
          &Map.delete(&1, "actor_is")
        )

      assert changes(diff(docs(), unnamed)) == [
               "- Decision changed (Job): **Book a bike in**",
               "  - No longer only the one it names decides"
             ]
    end

    test "a state new, renamed or made final, and a new move between states" do
      renamed = put_node(docs(), "status:workshop.jobs:job:booked", "label", "Waiting")
      lines = changes(diff(docs(), renamed))
      assert "- State changed (Job): **Waiting**" in lines
      assert "  - Was called Booked" in lines
      assert "  - Only while, now also: Waiting" in lines
      assert "  - Starts as now: Waiting (was: Booked)" in lines

      final = put_node(docs(), "status:workshop.jobs:job:in_repair", "final", true)

      assert changes(diff(docs(), final)) == [
               "- State changed (Job): **In repair**",
               "  - Now final"
             ]

      moved =
        add(docs(), "relations", "transition", %{
          "id" => "transition:direct",
          "from" => "status:workshop.jobs:job:booked",
          "to" => "status:workshop.jobs:job:done",
          "event" => "event:workshop.jobs:bike_returned"
        })

      assert changes(diff(docs(), moved)) == [
               "- New move between states (Job): From **Booked** to **Done** when Bike returned"
             ]
    end

    test "an example new or dropped, under its own heading" do
      scenario = %{
        "id" => "scenario:new",
        "description" => "a second bike on one booking is refused",
        "target" => @job,
        "covers" => [],
        "given" => [],
        "command" => %{"command" => "command:workshop.jobs:book_job", "data" => %{}},
        "expect" => %{}
      }

      parts = diff(docs(), add(docs(), "scenarios", "unit", scenario))

      assert changes(parts) == [
               "- New example (Book a bike in): a second bike on one booking is refused"
             ]

      assert text(parts) =~ "## Examples"
    end

    test "another event that keeps a promise, given or taken away" do
      kept =
        Workshop.update(docs(), "process", "workshop.repair", fn doc ->
          put_in(doc, ["relations", "or_else"], [
            relation(
              "or_else",
              "event:workshop.jobs:note_added",
              "promise:workshop.repair:returned_within_a_week"
            )
          ])
        end)

      assert changes(diff(docs(), kept)) == [
               "- Promise changed: **Once Job booked, then Bike returned**",
               "  - Also kept by, now also: Note added"
             ]

      assert changes(diff(kept, docs())) == [
               "- Promise changed: **Once Job booked, then Bike returned**",
               "  - Also kept by, no longer: Note added"
             ]
    end

    test "what opens or keeps a promise, whether or not the promise has a label" do
      promise = "promise:workshop.repair:returned_within_a_week"

      opened_by = fn documents, event ->
        opens = [relation("opens", "event:workshop.jobs:" <> event, promise)]

        Workshop.update(
          documents,
          "process",
          "workshop.repair",
          &put_in(&1, ["relations", "opens"], opens)
        )
      end

      assert changes(diff(docs(), opened_by.(docs(), "repair_started"))) == [
               "- Promise changed: **Once Repair started, then Bike returned**",
               "  - Was: Once Job booked, then Bike returned"
             ]

      labelled = put_node(docs(), promise, "label", "The bike goes back in time")

      assert changes(diff(labelled, opened_by.(labelled, "repair_started"))) == [
               "- Promise changed: **The bike goes back in time**",
               "  - What must happen now: Once Repair started, then Bike returned " <>
                 "(was: Once Job booked, then Bike returned)"
             ]

      assert changes(diff(docs(), labelled)) == [
               "- Promise changed: **The bike goes back in time**",
               "  - What must happen: Once Job booked, then Bike returned",
               "  - Was: Once Job booked, then Bike returned"
             ]
    end

    test "a process manager new or dropped, by its name" do
      chase = "process_manager:workshop.jobs:deposit_chase"

      chased =
        docs()
        |> add("nodes", "process_manager", node(chase, "Deposit chase", %{"state" => []}))
        |> add("relations", "starts", relation("starts", "event:workshop.jobs:job_booked", chase))

      assert changes(diff(docs(), chased)) == [
               "- New process manager: **Deposit chase**. A run starts when Job booked"
             ]

      assert changes(diff(chased, docs())) == ["- Process manager dropped: Deposit chase"]
    end

    test "a deadline given to a process that had none" do
      none =
        Workshop.update(docs(), "process", "workshop.repair", fn doc ->
          update_in(doc, ["nodes", "process", Access.at(0)], &Map.delete(&1, "deadline"))
        end)

      assert changes(diff(none, docs())) == [
               "- Process changed: **A repair, from booking to collection**",
               "  - A run should end within now: 7 days (was: none)",
               "  - Its deadline is not yet confirmed by the owner"
             ]
    end

    test "a stage inserted: the new stage, and the order, nothing else" do
      inserted =
        Workshop.update(docs(), "process", "workshop.repair", fn doc ->
          update_in(doc, ["nodes", "stage"], fn [first | rest] ->
            [
              first,
              %{
                "id" => "stage:workshop.repair:diagnosis",
                "name" => "diagnosis",
                "label" => "Diagnosis",
                "source" => nil,
                "process" => "process:workshop.repair"
              }
              | rest
            ]
          end)
        end)

      assert changes(diff(docs(), inserted)) == [
               "- Stages now in this order: Intake, Diagnosis, Repair, Collection.",
               "- New stage: Stage 2, **Diagnosis**"
             ]
    end

    test "an actor renamed: the actor, and every decision it makes" do
      renamed = put_node(docs(), "actor:Workshop.Domain:mechanic", "label", "Technician")
      text = text(diff(docs(), renamed))
      assert text =~ "- Role changed: **Technician**\n  - Was called Mechanic"

      assert text =~
               "- Decision changed (Job): **Start the repair**\n  - Decided by, now also: Technician\n  - Decided by, no longer: Mechanic"

      assert text =~ "Accountable, now also: Technician"
    end
  end

  describe "a rule that is still in force is never written as dropped" do
    @assigned "constraint:workshop.jobs:command:start_repair:mechanic_assigned"
    @return "command:workshop.jobs:return_bike"

    test "when a decision's own rule becomes the unit's, and refuses a second decision" do
      now = "invariant:workshop.jobs:unit:job:mechanic_assigned"

      shared =
        docs()
        |> drop("nodes", "constraint", &(&1["id"] == @assigned))
        |> drop("relations", "refused_on", &(&1["to"] == @assigned))
        |> add("nodes", "invariant", node(now, "A mechanic is assigned", %{"of" => @job}))
        |> add("relations", "refused_on", relation("refused_on", @start, now))
        |> add("relations", "refused_on", relation("refused_on", @return, now))

      assert [part] = diff(docs(), shared)
      assert part.rules == 1

      assert changes([part]) == [
               "- Rule changed (Job): **A mechanic is assigned**",
               "  - Refuses, now also: Hand the bike back"
             ]
    end

    test "when its id changes in the code and it refuses one decision more" do
      renamed = "invariant:workshop.jobs:unit:job:single_booking"

      after_documents =
        docs()
        |> Workshop.rename("booked_once", "single_booking")
        |> add("relations", "refused_on", relation("refused_on", @return, renamed))

      assert changes(diff(docs(), after_documents)) == [
               "- Rule changed (Job): **A job is booked once**",
               "  - Refuses, now also: Hand the bike back"
             ]
    end

    test "when two decisions had it each, and it is one rule of the unit now" do
      own = "constraint:workshop.jobs:command:return_bike:mechanic_assigned"
      now = "invariant:workshop.jobs:unit:job:mechanic_assigned"

      each =
        docs()
        |> add("nodes", "constraint", node(own, "A mechanic is assigned", %{"of" => @return}))
        |> add("relations", "refused_on", relation("refused_on", @return, own))

      shared =
        docs()
        |> drop("nodes", "constraint", &(&1["id"] == @assigned))
        |> drop("relations", "refused_on", &(&1["to"] == @assigned))
        |> add("nodes", "invariant", node(now, "A mechanic is assigned", %{"of" => @job}))
        |> add("relations", "refused_on", relation("refused_on", @start, now))
        |> add("relations", "refused_on", relation("refused_on", @return, now))

      assert diff(each, shared) == []
    end

    test "when two decisions have it each, and one of them no longer does" do
      own = "constraint:workshop.jobs:command:return_bike:mechanic_assigned"

      each =
        docs()
        |> add("nodes", "constraint", node(own, "A mechanic is assigned", %{"of" => @return}))
        |> add("relations", "refused_on", relation("refused_on", @return, own))

      changed = [
        "- Rule changed (Job): **A mechanic is assigned**",
        "  - Refuses, no longer: Hand the bike back"
      ]

      assert [part] = diff(each, docs())
      assert part.rules == 1
      assert changes([part]) == changed

      renamed = Workshop.rename(docs(), "workshop.jobs", "workshop.bikes")
      repairs = Enum.filter(diff(each, renamed), &(&1.heading == "Repairs"))
      assert Enum.take(changes(repairs), 2) == changed
      refute text(repairs) =~ "Rule dropped"
    end

    test "when another rule of the unit now has its words" do
      reworded =
        docs()
        |> put_node(@once, "label", "A mechanic is assigned")
        |> drop("nodes", "constraint", &(&1["id"] == @assigned))
        |> drop("relations", "refused_on", &(&1["to"] == @assigned))

      changed = changes(diff(docs(), reworded))

      assert "- Rule reworded (Job): A mechanic is assigned — was: A job is booked once" in changed

      refute Enum.any?(changed, &(&1 =~ "Rule dropped"))
    end

    test "nor as reworded when it gives its words to one that is new" do
      new = "invariant:workshop.jobs:unit:job:once_more"

      swapped =
        docs()
        |> put_node(@once, "label", "A job has one bike")
        |> add("nodes", "invariant", node(new, "A job is booked once", %{"of" => @job}))

      assert changes(diff(docs(), swapped)) == [
               "- New rule (Job): A job has one bike",
               "  - Refuses: Book a bike in, Start the repair.",
               "- Rule changed (Job): **A job is booked once**",
               "  - Refuses, no longer: Book a bike in; Start the repair"
             ]
    end
  end

  describe "two rules of one unit in the same words are one rule" do
    @one "invariant:workshop.jobs:unit:job:key_in_box"
    @two "invariant:workshop.jobs:unit:job:key_in_the_box"

    # The workshop with both rules, each with the decisions it refuses.
    defp keys(one, two) do
      both =
        for id <- [@one, @two], reduce: docs() do
          documents ->
            add(
              documents,
              "nodes",
              "invariant",
              node(id, "The key is in the box", %{"of" => @job})
            )
        end

      for {id, refused} <- [{@one, one}, {@two, two}], decision <- refused, reduce: both do
        documents ->
          add(documents, "relations", "refused_on", relation("refused_on", decision, id))
      end
    end

    test "when they swap what they refuse, or one takes over what the other refused" do
      assert diff(keys([@start], [@return]), keys([@return], [@start])) == []
      assert diff(keys([@start, @return], [@return]), keys([@return], [@start, @return])) == []
      assert diff(keys([@start, @return], []), keys([@start], [@return])) == []
    end

    test "when a decision is refused by neither any more, or by one of them now" do
      assert [part] = diff(keys([@start], [@return]), keys([], [@return]))
      assert part.rules == 1

      assert changes([part]) == [
               "- Rule changed (Job): **The key is in the box**",
               "  - Refuses, no longer: Start the repair"
             ]

      assert changes(diff(keys([], [@return]), keys([@start], [@return]))) == [
               "- Rule changed (Job): **The key is in the box**",
               "  - Refuses, now also: Start the repair"
             ]
    end

    test "but one that moves beside the other, or takes its words, has a line of its own alone" do
      bay = node("unit:workshop.jobs:bay", "Work bay", %{"identity" => ["bay_id"], "type" => nil})
      here = keys([@start], [@return]) |> add("nodes", "unit", bay)
      apart = put_node(here, @two, "of", bay["id"])

      assert changes(diff(apart, here)) == [
               "- Rule changed (Job): **The key is in the box**",
               "  - Moved from Work bay"
             ]

      board = &put_node(&1, @two, "label", "The key hangs on the board")
      reworded = "- Rule reworded (Job): The key is in the box — was: The key hangs on the board"
      assert changes(diff(board.(here), here)) == [reworded]

      # The first one still refuses what the second one no longer does.
      both = board.(keys([@start], [@start, @return]))
      assert changes(diff(both, keys([@start], [@return]))) == [reworded]
    end

    test "but the one left is in force when the other moves away or gets other words" do
      bay = node("unit:workshop.jobs:bay", "Work bay", %{"identity" => ["bay_id"], "type" => nil})
      here = keys([@start], [@return]) |> add("nodes", "unit", bay)

      left = [
        "- Rule changed (Job): **The key is in the box**",
        "  - Refuses, no longer: Hand the bike back"
      ]

      assert changes(diff(here, put_node(here, @two, "of", bay["id"]))) ==
               left ++
                 [
                   "- New rule (Work bay): The key is in the box",
                   "  - Refuses: Hand the bike back."
                 ]

      assert changes(diff(here, put_node(here, @two, "label", "The key hangs on the board"))) ==
               left ++
                 [
                   "- New rule (Job): The key hangs on the board",
                   "  - Refuses: Hand the bike back."
                 ]
    end

    test "nor changed when they are renamed in code" do
      swapped = keys([@return], [@start])

      assert diff(keys([@start], [@return]), Workshop.rename(swapped, "key_in_", "box_key_")) ==
               []

      # The contract's new name still gives lines about its calculations.
      moved = diff(keys([@start], [@return]), Workshop.rename(swapped, @jobs, "workshop.bikes"))
      refute text(moved) =~ "The key is in the box"
    end
  end

  describe "the words a change uses" do
    test "are listed when only something about the word changed, and not for its own line" do
      avoided =
        Workshop.update(docs(), "domain", nil, fn domain ->
          update_in(
            domain,
            ["nodes", "context", Access.at(0), "terms", Access.at(0), "avoid"],
            &(&1 ++ [%{"text" => "Card"}])
          )
        end)

      assert [part] = diff(docs(), avoided)
      assert part.markdown =~ "- Word changed: **Job**\n"
      refute part.markdown =~ "## Words used here"

      assert [part] = diff(docs(), put_node(avoided, @once, "label", "A job is booked only once"))
      assert part.markdown =~ "- Word changed: **Job**\n"

      assert String.ends_with?(
               part.markdown,
               "- **Job**\n  - In pl: **Zlecenie**: Rower przyjęty do naprawy\n"
             )
    end

    test "are not listed for a context that is gone, which nothing defines now" do
      named =
        Workshop.update(docs(), "domain", nil, fn domain ->
          update_in(domain, ["nodes", "context"], fn contexts ->
            Enum.map(contexts, fn context ->
              Map.put(context, "terms", [
                %{
                  "text" => "Application",
                  "definition" => nil,
                  "avoid" => [],
                  "translations" => [%{"language" => "pl", "text" => "Wniosek", "avoid" => []}]
                }
              ])
            end)
          end)
        end)

      gone =
        Workshop.update(named, "domain", nil, fn domain ->
          update_in(domain, ["nodes", "context"], &Enum.take(&1, 1))
        end)

      part = Enum.find(diff(named, gone), &(&1.markdown =~ "It is no longer part"))
      refute part.markdown =~ "Wniosek"
    end
  end

  test "a text only wrapped anew is no change" do
    wrapped = put_node(docs(), @once, "label", "A job\n  is booked once\n")
    assert diff(docs(), wrapped) == []
  end

  test "rules newly described stand on a line each" do
    after_documents =
      add(
        docs(),
        "nodes",
        "constraint",
        node(
          "constraint:workshop.jobs:query:open_jobs:own",
          "Only one's own; never a colleague's",
          %{"of" => "query:workshop.jobs:open_jobs"}
        )
      )

    before =
      Enum.map(after_documents, fn doc ->
        if doc["kind"] == "contract",
          do: update_in(doc, ["nodes"], &Map.delete(&1, "constraint")),
          else: doc
      end)

    assert [part] = diff(before, after_documents)

    assert changes([part]) == [
             "- Rule (Job): A mechanic is assigned",
             "  - Refuses: Start the repair.",
             "- Question: **Open jobs**",
             "  - Rule: Only bikes not yet returned",
             "  - Rule: Only one's own; never a colleague's"
           ]

    assert part.rules == 3
  end

  test "one that goes and one that comes are both told, when they say or belong to something else" do
    status = &Workshop.rename(docs(), "job:done", &1)
    closed = put_node(status.("job:closed"), "status:workshop.jobs:job:closed", "label", "Closed")
    lines = changes(diff(docs(), closed))
    assert "- New state (Job): **Closed**, final" in lines
    assert "- State dropped (Job): Done" in lines

    bay = node("unit:workshop.jobs:bay", "Work bay", %{"identity" => ["bay_id"], "type" => nil})
    there = put_node(status.("bay:done"), "status:workshop.jobs:bay:done", "unit", bay["id"])
    lines = changes(diff(docs(), add(there, "nodes", "unit", bay)))
    assert "- New state (Work bay): **Done**, final" in lines
    assert "- State dropped (Job): Done" in lines

    [repairs, parts | _] =
      for doc <- docs(), context <- doc["nodes"]["context"] || [], do: context

    [job] = for %{"text" => "Job"} = term <- repairs["terms"], do: term
    left = put_node(docs(), repairs["id"], "terms", List.delete(repairs["terms"], job))
    lines = changes(diff(docs(), put_node(left, parts["id"], "terms", [job | parts["terms"]])))
    assert Enum.any?(lines, &(&1 =~ "New word: **Job**"))
    assert "- Word dropped: Job" in lines
  end

  test "what gets another id in the code while it changes has changed: it is not new and dropped" do
    step = Workshop.rename(docs(), "start_repair", "begin_repair")
    step = put_node(step, "command:workshop.jobs:begin_repair", "description", "Starts the work")

    assert changes(diff(docs(), step)) == [
             "- Decision changed (Job): **Start the repair**",
             "  - Description now: Starts the work (was: none)"
           ]

    question = Workshop.rename(docs(), "open_jobs", "jobs_now")
    no_rule = drop(question, "nodes", "constraint", &(&1["of"] == "query:workshop.jobs:jobs_now"))

    assert changes(diff(docs(), no_rule)) == [
             "- Rule dropped (Open jobs): Only bikes not yet returned"
           ]

    # A reaction with the name of a question that is gone is not that question.
    gone = drop(docs(), "nodes", "query", &(&1["label"] == "Open jobs"))
    reaction = node("policy:workshop.jobs:open_jobs", "Open jobs", %{})

    assert changes(diff(docs(), add(gone, "nodes", "policy", reaction))) == [
             "- New reaction: **Open jobs**",
             "- Question dropped: Open jobs"
           ]

    # The steps and timers of a process manager are found under it.
    one = "invariant:workshop.bikes:process_manager:collection_chase:one_job"
    contract = Workshop.rename(docs(), @jobs, "workshop.bikes")
    lines = changes(diff(docs(), put_node(contract, one, "label", "A run chases one bike")))
    was = "- Rule reworded (Collection chase): A run chases one bike — was: A run chases one job"
    assert [^was | calculations] = lines
    assert length(calculations) == 3
  end

  test "of two decisions with one name, each is found again by what it states" do
    remind = fn id, description ->
      facts = %{"unit" => @job, "description" => description}
      node("command:workshop.jobs:#{id}", "Remind the customer", facts)
    end

    two = &(docs() |> add("nodes", "command", &1) |> add("nodes", "command", &2))
    before = two.(remind.("a", "By mail"), remind.("b", "By phone"))
    assert diff(before, two.(remind.("c", "By phone"), remind.("d", "By mail"))) == []

    for {same, was} <- [{"By mail", "By phone"}, {"By phone", "By mail"}] do
      now = two.(remind.("c", same), remind.("d", "By letter"))

      assert changes(diff(before, now)) == [
               "- Decision changed (Job): **Remind the customer**",
               "  - Description now: By letter (was: #{was})"
             ]
    end
  end

  test "of two rules of a question with one name, one has other words and the other is dropped" do
    open = "query:workshop.jobs:open_jobs"

    asked = fn labels ->
      for {label, place} <- Enum.with_index(labels),
          reduce: drop(docs(), "nodes", "constraint", &(&1["of"] == open)) do
        documents ->
          id = "constraint:workshop.jobs:query:open_jobs:#{place}"
          rule = node(id, label, %{"of" => open, "name" => "rule"})
          add(documents, "nodes", "constraint", rule)
      end
    end

    before = asked.(["Only bikes not yet returned", "Only bikes of this week"])

    assert changes(diff(before, asked.(["Only bikes in the workshop"]))) == [
             "- Rule reworded (Open jobs): Only bikes in the workshop — was: Only bikes not yet returned",
             "- Rule dropped (Open jobs): Only bikes of this week"
           ]
  end

  test "rules that are dropped stand in the order of the description" do
    key = node("invariant:workshop.jobs:unit:job:key", "The key is in the box", %{"of" => @job})
    before = add(docs(), "nodes", "invariant", key)
    gone = [@once, key["id"], @assigned]

    now =
      before
      |> drop("nodes", "invariant", &(&1["id"] in gone))
      |> drop("nodes", "constraint", &(&1["id"] in gone))
      |> drop("relations", "refused_on", &(&1["to"] in gone))

    assert changes(diff(before, now)) == [
             "- Rule dropped (Job): A job is booked once",
             "- Rule dropped (Job): The key is in the box",
             "- Rule dropped (Job): A mechanic is assigned"
           ]
  end

  describe "moves" do
    test "a rule moved to another unit is dropped there and new here" do
      [rule] =
        for doc <- docs(),
            doc["contract"] == "workshop.quotes",
            r <- doc["nodes"]["invariant"],
            do: r

      moved = %{rule | "id" => "invariant:workshop.jobs:unit:job:accepted_once", "of" => @job}

      after_documents =
        docs()
        |> Workshop.update("contract", "workshop.quotes", &put_in(&1, ["nodes", "invariant"], []))
        |> add("nodes", "invariant", moved)

      lines = changes(diff(docs(), after_documents))
      assert "- New rule (Job): A quote is accepted once" in lines
      assert "- Rule dropped (Quote): A quote is accepted once" in lines
    end

    test "a decision moved to another unit, and a unit renamed once" do
      bay =
        node("unit:workshop.jobs:bay", "Work bay", %{
          "unit_kind" => "aggregate",
          "identity" => [],
          "state" => []
        })

      with_bay = add(docs(), "nodes", "unit", bay)
      moved = put_node(with_bay, @start, "unit", "unit:workshop.jobs:bay")

      # The decision's own rule is a rule of its unit, and moves with it.
      assert changes(diff(with_bay, moved)) == [
               "- Rule changed (Work bay): **A mechanic is assigned**",
               "  - Moved from Job",
               "- Decision changed (Work bay): **Start the repair**",
               "  - Moved from Job"
             ]

      # When both units have one name, a reader sees no move.
      twins = put_node(with_bay, bay["id"], "label", "Job")
      assert diff(twins, put_node(twins, @start, "unit", bay["id"])) == []

      # Nor when its unit alone has another name. It moved when another unit took that name.
      bench = put_node(with_bay, @job, "label", "Bench")
      job = put_node(bench, bay["id"], "label", "Job")

      moves =
        &Enum.count(changes(diff(with_bay, &1)), fn line -> line == "  - Moved from Job" end)

      assert {moves.(job), moves.(put_node(job, @start, "unit", bay["id"]))} == {0, 2}

      # Also when its own unit is gone.
      take = node("command:workshop.jobs:take_bay", "Take a bay", %{"unit" => bay["id"]})
      rack = %{bay | "id" => "unit:workshop.jobs:rack", "label" => "Rack"}
      before = with_bay |> add("nodes", "unit", rack) |> add("nodes", "command", take)

      now =
        docs()
        |> add("nodes", "unit", %{rack | "label" => "Work bay"})
        |> add("nodes", "command", %{take | "unit" => rack["id"]})

      assert changes(diff(before, now)) == [
               "- Unit changed: **Work bay**",
               "  - Was called Rack",
               "- Decision changed (Work bay): **Take a bay**",
               "  - Moved from Work bay",
               "- Unit dropped: Work bay"
             ]

      # But not when both had that name.
      twins = put_node(before, rack["id"], "label", "Work bay")
      assert changes(diff(twins, now)) == ["- Unit dropped: Work bay"]

      relabelled = put_node(docs(), @job, "label", "Bike job")

      assert changes(diff(docs(), relabelled)) == [
               "- Unit changed: **Bike job**",
               "  - Was called Job"
             ]
    end

    test "a contract that goes to another context, and all that it states goes with it" do
      move = &put_node(&1, "contract:workshop.jobs", "context", @parts)
      told = &Enum.join(changes(diff(docs(), move.(&1))), "\n")

      for line <- [
            "Rule changed (Job): **A job is booked once**",
            "Decision changed (Job): **Start the repair**",
            "Question changed: **Open jobs**"
          ] do
        assert told.(docs()) =~ "- #{line}\n  - Moved here from Repairs\n"
      end

      # A rule gets other words at the same time, or those of another rule.
      once = &told.(put_node(docs(), @once, "label", &1))

      assert once.("A job has one bike") =~
               "- Rule changed (Job): **A job has one bike**\n  - Moved here from Repairs\n" <>
                 "- Rule reworded (Job): A job has one bike — was: A job is booked once\n"

      assert once.("A mechanic is assigned") =~
               "- Rule changed (Job): **A mechanic is assigned**\n  - Moved here from Repairs\n" <>
                 "- Rule reworded (Job): A mechanic is assigned — was: A job is booked once\n"

      # Renamed in code at the same time: a rule, a decision, a question and a unit.
      for {old, new} <- [
            {"booked_once", "once"},
            {"start_repair", "begin_repair"},
            {"open_jobs", "jobs_now"},
            {@job, "unit:workshop.jobs:bike_job"}
          ] do
        assert told.(Workshop.rename(docs(), old, new)) == told.(docs())
      end

      # Dropped at the same time: told where it stood, also when that context is gone.
      silent = Workshop.update(move.(docs()), "contract", @jobs, &Map.delete(&1, "description"))
      kinds = ~w(invariant query policy effect process_manager domain_service)

      dropped =
        for kind <- kinds, reduce: silent do
          documents -> drop(documents, "nodes", kind, fn _node -> true end)
        end

      nouns =
        ["Rule", "Purpose", "Reaction", "Process manager", "Step of a process manager", "Timer"] ++
          ["Question", "Calculation"]

      told = gone(diff(docs(), dropped))
      assert gone(diff(docs(), merge(dropped, "workshop.quotes", @repairs, @parts))) == told
      assert Enum.uniq(for {scope, _noun, _line} <- told, do: scope) == ["Repairs"]
      assert Enum.uniq(for {_scope, noun, _line} <- told, do: noun) == nouns
    end

    test "a contract that goes to another context, and states nothing there" do
      nothing = &Map.new(&1, fn {kind, _nodes} -> {kind, []} end)

      now =
        docs()
        |> put_node("contract:workshop.jobs", "context", @parts)
        |> Workshop.update("contract", @jobs, fn jobs ->
          jobs |> Map.delete("description") |> Map.update!("nodes", nothing)
        end)

      told = gone(diff(docs(), now))
      assert {"Repairs", "Rule", "- Rule dropped (Job): A job is booked once"} in told
      assert gone(diff(docs(), merge(now, "workshop.quotes", @repairs, @parts))) == told

      # What another contract there states in the same words is new: it did not come with this one.
      unit = node("unit:workshop.stock:job", "Job", %{"identity" => [], "type" => nil})
      parts = diff(docs(), add(now, "nodes", "unit", unit, "workshop.stock"))
      assert "- New unit: **Job**" in changes(parts)
      assert gone(parts) == told
    end

    test "a question goes to another contract of the context, and no other one there is described" do
      free = fn contract ->
        text = %{"description" => "Stands with no bike"}
        question = node("query:#{contract}:free", "Free stands", text)
        add(docs(), "nodes", "query", question, contract)
      end

      assert diff(free.(@jobs), free.("workshop.quotes")) == []
      assert diff(free.("workshop.quotes"), free.(@jobs)) == []
    end

    test "of two contexts that become one, what is gone stood in the one that it left" do
      # Parts has a unit, a rule and a question in the words of those of Repairs.
      stock = "workshop.stock"
      unit = node("unit:workshop.stock:job", "Job", %{"identity" => [], "type" => nil})
      once = node("invariant:workshop.stock:unit:job:once", "A job is booked once", %{})

      before =
        docs()
        |> add("nodes", "unit", unit, stock)
        |> add("nodes", "invariant", Map.put(once, "of", unit["id"]), stock)
        |> add("nodes", "query", node("query:workshop.stock:open_jobs", "Open jobs", %{}), stock)

      silent = Workshop.update(docs(), "contract", stock, &Map.delete(&1, "description"))
      one = put_node(silent, "contract:" <> stock, "context", @repairs)

      for now <- [one, merge(silent, stock, @parts, @repairs)] do
        parts = diff(before, now)
        refute Enum.any?(changes(parts), &(&1 =~ "New "))

        assert gone(parts) == [
                 {"Parts", "Rule", "- Rule dropped (Job): A job is booked once"},
                 {"Parts", "Unit", "- Unit dropped: Job"},
                 {"Parts", "Purpose",
                  "- Purpose dropped: Keeps the spare parts the workshop fits."},
                 {"Parts", "Question", "- Question dropped: Open jobs"}
               ]
      end
    end

    test "what another contract of the context keeps, when its own contract goes, has not changed" do
      stand = fn contract ->
        unit = node("unit:#{contract}:stand", "Stand", %{"identity" => [], "type" => nil})
        decision = node("command:#{contract}:take_stand", "Take a stand", %{"unit" => unit["id"]})
        rule = node("invariant:#{contract}:unit:stand:one", "One bike", %{"of" => unit["id"]})

        docs()
        |> add("nodes", "unit", unit, contract)
        |> add("nodes", "command", decision, contract)
        |> add("nodes", "invariant", rule, contract)
        |> add("nodes", "query", node("query:#{contract}:free", "Free stands", %{}), contract)
      end

      now = put_node(stand.("workshop.quotes"), "contract:workshop.jobs", "context", @parts)
      lines = changes(diff(stand.(@jobs), now))
      assert "- Question changed: **Open jobs**" in lines
      refute Enum.any?(lines, &(&1 =~ ~r/stand|One bike/i))

      # Its own contract has one of that name too, where it is now: a new one there.
      both = add(now, "nodes", "query", node("query:workshop.jobs:free_now", "Free stands", %{}))
      lines = changes(diff(stand.(@jobs), both))
      assert Enum.filter(lines, &(&1 =~ "stands")) == ["- New question: **Free stands**"]
    end

    test "what a context drops while it gets another name in the code stood in it" do
      renamed = Workshop.rename(docs(), "Workshop.Domain:repairs", "Workshop.Domain:workshop")
      now = drop(renamed, "nodes", "query", fn _node -> true end)
      assert gone(diff(docs(), now)) == [{"Repairs", "Question", "- Question dropped: Open jobs"}]
    end

    test "a context gone from the application" do
      gone =
        docs()
        |> Workshop.update("domain", nil, fn doc ->
          doc
          |> update_in(["nodes", "context"], &Enum.reject(&1, fn c -> c["name"] == "parts" end))
          |> update_in(
            ["nodes", "contract"],
            &Enum.reject(&1, fn c -> c["context"] == "context:Workshop.Domain:parts" end)
          )
          |> put_in(["relations", "customer_supplier"], [])
        end)
        |> Enum.reject(&(&1["contract"] == "workshop.stock"))

      text = text(diff(docs(), gone))

      assert text =~
               "# Parts — what changed\n\nWhat changed in this context since the earlier description.\n\nIt is no longer part of the application."

      assert text =~ "- Context dropped: Parts"
    end
  end

  test "a combined edit is written as its golden file says, with the same ids each time" do
    after_documents =
      docs()
      |> put_node(@once, "label", "A job is booked only once")
      |> add(
        "relations",
        "may_issue",
        relation("may_issue", "actor:Workshop.Domain:customer", @start)
      )
      |> put_node("status:workshop.jobs:job:in_repair", "final", true)
      |> put_node("actor:Workshop.Domain:customer", "label", "Rider")

    parts = diff(docs(), after_documents)

    actual =
      Enum.map_join(parts, "\n", fn part ->
        "<!-- part #{part.id}: #{part.scope} #{part.key}, #{part.index} of #{part.count}, " <>
          "#{part.rules} rules, #{part.words} words, #{part.bytes} bytes -->\n" <> part.markdown
      end)

    if System.get_env("UPDATE_GOLDEN"), do: File.write!(@golden, actual)

    assert actual == File.read!(@golden)
    assert diff(docs(), after_documents) == parts
  end

  test "two statements of one id are refused, also when the other set knows none of their kind" do
    [domain, jobs, quotes | rest] = docs()
    [once | _] = jobs["nodes"]["invariant"]
    [%{"of" => unit} | _] = quotes["nodes"]["invariant"]
    again = update_in(quotes, ["nodes", "invariant"], &[%{once | "of" => unit} | &1])
    twice = [domain, jobs, again | rest]
    none = for doc <- docs(), do: Map.update!(doc, "nodes", &Map.delete(&1, "invariant"))

    for {before, now} <- [{twice, none}, {none, twice}] do
      assert_raise ArgumentError, ~r/two statements have one id or name: {:rule, /, fn ->
        diff(before, now)
      end
    end
  end

  test "two sets of different domains are refused" do
    other = Workshop.update(docs(), "domain", nil, &Map.put(&1, "domain", "Other.Domain"))
    other = Enum.map(other, &Map.put(&1, "domain", "Other.Domain"))
    assert_raise ArgumentError, ~r/different domains/, fn -> diff(docs(), other) end
  end
end
