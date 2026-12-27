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

  defp docs, do: Workshop.documents()

  defp put_node(documents, id, key, value),
    do: Workshop.update_node(documents, id, &Map.put(&1, key, value))

  defp add(documents, section, group, entry) do
    Workshop.update(
      documents,
      "contract",
      @jobs,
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

    test "nor left out when a rule gives its words to one that is new" do
      new = "invariant:workshop.jobs:unit:job:once_more"

      swapped =
        docs()
        |> put_node(@once, "label", "A job has one bike")
        |> add("nodes", "invariant", node(new, "A job is booked once", %{"of" => @job}))

      changed = changes(diff(docs(), swapped))
      assert "- Rule reworded (Job): A job has one bike — was: A job is booked once" in changed
      assert "- New rule (Job): A job is booked once" in changed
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

      other = put_node(here, @two, "label", "The key hangs on the board")

      assert changes(diff(other, here)) == [
               "- Rule reworded (Job): The key is in the box — was: The key hangs on the board"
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

    # No engine writes such an id, and the schema allows it.
    test "nor does a rule with the id of a unit stop the change" do
      bay = node("unit:workshop.jobs:bay", "Work bay", %{"identity" => ["bay_id"], "type" => nil})
      units = add(docs(), "nodes", "unit", bay)

      rules = fn list ->
        for {id, unit, label} <- list, reduce: units do
          documents -> add(documents, "nodes", "invariant", node(id, label, %{"of" => unit}))
        end
      end

      board = "The key hangs on the board"

      before =
        rules.([
          {@one, @job, "The key is in the box"},
          {@job, @job, board},
          {"k", bay["id"], "The bay is free"}
        ])

      now =
        rules.([
          {@two, @job, "The key is in the box"},
          {bay["id"], @job, board},
          {"k", bay["id"], "The key is in the box"}
        ])

      assert changes(diff(before, now)) == [
               "- Rule reworded (Work bay): The key is in the box — was: The bay is free"
             ]
    end

    test "nor does it hide what changed about that unit, or write its own line twice" do
      bay = node("unit:workshop.jobs:bay", "Work bay", %{"identity" => ["bay_id"], "type" => nil})
      units = add(docs(), "nodes", "unit", bay)
      rule = node(bay["id"], "The key is in the box", %{"of" => @job})
      before = add(units, "nodes", "invariant", rule)

      assert changes(
               diff(
                 before,
                 put_node(units, bay["id"], "label", "Repair bay")
                 |> add("nodes", "invariant", rule)
               )
             ) == [
               "- Unit changed: **Repair bay**",
               "  - Was called Work bay"
             ]

      refusing = add(before, "relations", "refused_on", relation("refused_on", @start, bay["id"]))

      assert changes(diff(before, refusing)) == [
               "- Rule changed (Job): **The key is in the box**",
               "  - Refuses, now also: Start the repair"
             ]

      gone = add(docs(), "nodes", "invariant", rule)
      assert changes(diff(before, gone)) == changes(diff(units, docs()))
      assert changes(diff(units, docs())) != []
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

      relabelled = put_node(docs(), @job, "label", "Bike job")

      assert changes(diff(docs(), relabelled)) == [
               "- Unit changed: **Bike job**",
               "  - Was called Job"
             ]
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

  test "two sets of different domains are refused" do
    other = Workshop.update(docs(), "domain", nil, &Map.put(&1, "domain", "Other.Domain"))
    other = Enum.map(other, &Map.put(&1, "domain", "Other.Domain"))
    assert_raise ArgumentError, ~r/different domains/, fn -> diff(docs(), other) end
  end
end
