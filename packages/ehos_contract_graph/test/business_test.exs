defmodule EhosContract.GraphRenderer.BusinessTest do
  # The business description of an application (#807): what it writes, what it never writes,
  # how it cuts a scope into parts, and that the same text keeps the same id.
  use ExUnit.Case, async: true

  alias EhosContract.GraphRenderer.Business
  alias EhosContract.GraphRenderer.Business.Part
  alias EhosContract.GraphRenderer.BusinessFixtures, as: Workshop

  @budget [rules: 60, bytes: 24_000]
  @golden Path.expand("fixtures/business/workshop.md", __DIR__)

  defp document(documents \\ Workshop.documents(), budget \\ @budget),
    do: Business.document(documents, budget)

  defp text(parts), do: Enum.map_join(parts, "\n", & &1.markdown)

  defp ids(parts), do: Enum.map(parts, & &1.id)

  # The parts as one file, each under a line that names it. `UPDATE_GOLDEN=1 mix test` writes it.
  defp golden(parts) do
    Enum.map_join(parts, "\n", fn part ->
      "<!-- part #{part.id}: #{part.scope} #{part.key}, #{part.index} of #{part.count}, " <>
        "#{part.rules} rules, #{part.words} words, #{part.bytes} bytes -->\n" <> part.markdown
    end)
  end

  test "the workshop is written as its golden file says, a context over the budget in two parts" do
    parts = document(Workshop.documents(), rules: 60, bytes: 3_000)
    actual = golden(parts)

    if System.get_env("UPDATE_GOLDEN"), do: File.write!(@golden, actual)

    assert actual == File.read!(@golden)
    assert [%Part{scope: :domain, heading: "Overview"} | _] = parts
    assert Enum.count(parts, &(&1.heading == "Repairs")) == 2
  end

  describe "the same content gives the same parts and the same ids" do
    test "whatever the order of the documents, rendered twice, or through JSON" do
      expected = document()
      assert document() == expected

      for seed <- 1..20 do
        :rand.seed(:exsss, {seed, seed, seed})
        assert document(Enum.shuffle(Workshop.documents())) == expected
      end

      through_json = Enum.map(Workshop.documents(), &(&1 |> JSON.encode!() |> JSON.decode!()))
      assert document(through_json) == expected
    end

    test "with keys, node kinds and relation types it does not know" do
      grown =
        Enum.map(Workshop.documents(), fn doc ->
          doc
          |> Map.put("added_later", %{"anything" => 1})
          |> put_in(["nodes", "kind_added_later"], [
            %{"id" => "x:1", "name" => "x", "label" => "X"}
          ])
          |> put_in(["relations", "type_added_later"], [
            %{"id" => "y", "from" => "x:1", "to" => "x:1"}
          ])
          |> update_in(["nodes"], fn nodes ->
            Map.new(nodes, fn {kind, list} ->
              {kind, Enum.map(list, &Map.put(&1, "key_added_later", true))}
            end)
          end)
        end)

      assert document(grown) == document()
    end

    test "a rule reworded in one context changes that context's parts from the one holding it" do
      budget = [rules: 60, bytes: 3_000]
      before = document(Workshop.documents(), budget)

      reworded =
        Workshop.update_node(
          Workshop.documents(),
          "constraint:workshop.jobs:query:open_jobs:not_returned",
          &Map.put(&1, "label", "Only bikes still in the workshop")
        )

      after_parts = document(reworded, budget)

      changed =
        for {b, a} <- Enum.zip(before, after_parts), b.id != a.id, do: {a.heading, a.index}

      assert changed == [{"Repairs", 2}]
      assert length(after_parts) == length(before)
    end
  end

  describe "what it writes" do
    setup do
      %{text: text(document())}
    end

    test "a process manager's command under the event or timer of that very step", %{text: text} do
      assert text =~
               "Done automatically: when Repair started, during a run (Collection chase); " <>
                 "when Reminder rings, during a run (Collection chase)."

      assert text =~ "- When Job booked, as a run starts: it sets Reminder"
      refute text =~ "when Job booked, during a run (Collection chase)"
    end

    test "a policy by the events it takes, and the commands it issues", %{text: text} do
      assert text =~ "Done automatically: when Payment taken (Return the bike once it is paid)"

      assert text =~
               "- **Return the bike once it is paid**: when Payment taken, it issues Hand the bike back"
    end

    test "a timer by its wait, or by a moment the run holds, never by its field", %{text: text} do
      assert text =~ "**Reminder** rings after 2 days, then remind customer"

      assert text =~
               "**Collection deadline** rings at a moment the run holds, then Hand the bike back"

      refute text =~ "collect_by"
    end

    test "an external system by the label of the operation asked of it", %{text: text} do
      assert text =~ "when Job booked, it asks Card payments: Charge a card"
      assert text =~ "- **Say thanks**: when Bike returned\n"
    end

    test "examples under the decision, fact, reaction or question they illustrate", %{text: text} do
      assert text =~ "Examples: a customer books a bike in; a job is not booked twice"
      assert text =~ "Examples: a mechanic notes a worn chain"
      assert text =~ "Examples: a booked job is chased after two days"
      assert text =~ "Examples: open jobs list the bikes not yet returned"
    end

    test "a rule of a unit and a decision's own rule, each on a line with the decisions it refuses",
         %{text: text} do
      assert text =~
               "### Rules\n\n" <>
                 "- A job is booked once\n  - Refuses: Book a bike in, Start the repair.\n" <>
                 "- A mechanic is assigned\n  - Refuses: Start the repair.\n"

      refute text =~ "Refused when it would break"
    end

    test "a rule of a manager, a query, a value and a calculation, each on a line", %{text: text} do
      for rule <- [
            "  - Rule: A run chases one job\n",
            "  - Rule: Only bikes not yet returned\n",
            "  - Rule: A repair time is more than zero minutes\n",
            "  - Rule: Every repair takes at least 15 minutes\n"
          ],
          do: assert(text =~ rule)

      refute text =~ "Its own rules"
      refute text =~ "Rules: "
    end

    test "two rules of one thing on two lines, whatever punctuation a rule holds" do
      two =
        Workshop.update_node(Workshop.documents(), "value:Workshop.Domain:repair_minutes", fn v ->
          update_in(
            v,
            ["invariants"],
            &(&1 ++ [%{"name" => "whole", "label" => "Whole minutes; no seconds"}])
          )
        end)

      assert text(document(two)) =~
               "- **Repair time**, in minutes\n" <>
                 "  - Rule: A repair time is more than zero minutes\n" <>
                 "  - Rule: Whole minutes; no seconds\n"
    end

    test "a value with its unit or its members' labels, and none with neither", %{text: text} do
      assert text =~ "- **Repair time**, in minutes"
      assert text =~ "- **Priority**, one of: Same day, This week"
      refute text =~ "Job reference"
    end

    test "who decides, never the seed, and the one a command names", %{text: text} do
      assert text =~ "Decided by: Customer, only the one the Job names."
      refute text =~ "Seed"
    end

    test "states, the final one, the first, and the moves between them", %{text: text} do
      assert text =~ "- **Done**, final"
      assert text =~ "- Starts as **Booked** when Job booked"
      assert text =~ "- From **Booked** to **In repair** when Repair started"
    end

    test "a process: its deadline, its stages, its promise", %{text: text} do
      assert text =~
               "A run should end within 7 days of its start, not yet confirmed by the owner."

      assert text =~ "- Stage 3, **Collection**: Bike returned (Repairs), which ends the run"

      assert text =~
               "- Once Job booked, then Bike returned, within 7 days (not yet confirmed by the owner)"
    end

    test "a promise with a label of its own, and what must happen" do
      labelled =
        Workshop.update_node(
          Workshop.documents(),
          "promise:workshop.repair:returned_within_a_week",
          &Map.put(&1, "label", "The bike goes back in time")
        )

      assert text(document(labelled)) =~
               "- The bike goes back in time, within 7 days (not yet confirmed by the owner)\n" <>
                 "  - Once Job booked, then Bike returned.\n"
    end

    test "a promise whose label is no text by its events alone, whatever decoder read it" do
      for none <- [:null, "", 5, ["a text of the document"]] do
        unlabelled =
          Workshop.update_node(
            Workshop.documents(),
            "promise:workshop.repair:returned_within_a_week",
            &Map.put(&1, "label", none)
          )

        assert document(unlabelled) == document()
      end
    end

    test "a promise's other event as one that keeps it, inside its window if it has one" do
      kept = kept_by_a_note(Workshop.documents())

      assert text(document(kept)) =~
               "- Once Job booked, then Bike returned, within 7 days (not yet confirmed by the owner)\n" <>
                 "  - Also kept, within the same time, by: Note added.\n"

      no_window =
        Workshop.update_node(
          kept,
          "promise:workshop.repair:returned_within_a_week",
          &Map.delete(&1, "within")
        )

      assert text(document(no_window)) =~
               "- Once Job booked, then Bike returned (not yet confirmed by the owner)\n" <>
                 "  - Also kept by: Note added.\n"
    end

    test "a contract or a process the domain names but the set lacks", %{text: text} do
      assert text =~
               "One of its contracts has no document here, so part of this context is not described."

      assert text =~
               "# A warranty claim\n\nA process of the application, which runs across its contexts.\n\n" <>
                 "It has no document here, so it is not described."
    end

    test "a label in another language as it was written", %{text: text} do
      assert text =~ "- **Zamów z wysyłką**"
    end
  end

  describe "the words a part uses" do
    @gloss "## Words used here\n\nThese words are defined in another part of this description.\n\n" <>
             "- **Job**\n  - In pl: **Zlecenie**: Rower przyjęty do naprawy\n"

    test "are listed with their translations in a part that does not define them" do
      parts = document(Workshop.documents(), rules: 60, bytes: 3_000)
      [first, second] = Enum.filter(parts, &(&1.heading == "Repairs"))
      process = Enum.find(parts, &(&1.heading == "A repair, from booking to collection"))

      assert first.markdown =~ "## Words\n\n- **Job**: A bike taken in for a repair"
      refute first.markdown =~ "## Words used here"

      assert String.ends_with?(second.markdown, "\n\n" <> @gloss)
      assert String.ends_with?(process.markdown, "\n\n" <> @gloss)
    end

    test "not a word the part does not use, nor a word without a translation" do
      parts = document()
      overview = Enum.find(parts, &(&1.heading == "Overview"))
      refute overview.markdown =~ "## Words used here"

      # "Spare part" has no translation, and the overview names the context "Parts".
      refute text(parts) =~ "- **Spare part**\n"
    end

    test "an inflected form of a word is a use of it" do
      inflected =
        Workshop.documents()
        |> Workshop.update("domain", nil, fn domain ->
          update_in(domain, ["nodes", "context", Access.at(0), "terms"], fn terms ->
            terms ++
              [
                %{
                  "text" => "Dętka",
                  "definition" => "Guma pod oponą, która trzyma powietrze",
                  "avoid" => [],
                  "translations" => [%{"language" => "en", "text" => "Inner tube", "avoid" => []}]
                }
              ]
          end)
        end)
        |> Workshop.update_node("domain_service:workshop.jobs:repair_time", fn service ->
          update_in(
            service,
            ["functions", Access.at(0), "rules", Access.at(0), "label"],
            fn _label -> "Na dętkę mechanik ma 20 minut" end
          )
        end)

      [_first, second] =
        Enum.filter(document(inflected, rules: 60, bytes: 3_000), &(&1.heading == "Repairs"))

      assert second.markdown =~ "- **Dętka**\n  - In en: **Inner tube**\n"
    end

    test "a translation reworded changes each part that has the word, and no other" do
      budget = [rules: 60, bytes: 3_000]

      reworded =
        Workshop.update(Workshop.documents(), "domain", nil, fn domain ->
          put_in(
            domain,
            [
              "nodes",
              "context",
              Access.at(0),
              "terms",
              Access.at(0),
              "translations",
              Access.at(0),
              "text"
            ],
            "Naprawa"
          )
        end)

      before = document(Workshop.documents(), budget)

      changed =
        for {b, a} <- Enum.zip(before, document(reworded, budget)),
            b.id != a.id,
            do: {a.heading, a.index}

      assert changed == [
               {"Repairs", 1},
               {"Repairs", 2},
               {"A repair, from booking to collection", 1}
             ]
    end

    test "are found whatever way their letters are encoded, up to a term of eight words" do
      with_term = fn text, label ->
        Workshop.documents()
        |> Workshop.update("domain", nil, fn domain ->
          put_in(domain, ["nodes", "context", Access.at(0), "terms"], [
            %{
              "text" => text,
              "definition" => nil,
              "avoid" => [],
              "translations" => [%{"language" => "en", "text" => "The word", "avoid" => []}]
            }
          ])
        end)
        |> Workshop.update_node("invariant:workshop.jobs:unit:job:booked_once", fn rule ->
          Map.put(rule, "label", label)
        end)
        |> document(rules: 60, bytes: 500)
        |> Enum.filter(&(&1.markdown =~ "## Words used here"))
      end

      assert [_part] = with_term.("Dętka", String.normalize("Nowa dętka", :nfd))
      assert [_part] = with_term.("a b c d e f g h", "a b c d e f g h")
      assert [] = with_term.("a b c d e f g h i", "a b c d e f g h i")
    end

    test "take half of the budget's bytes at most, and a word that does not fit is left out" do
      long = String.duplicate("long ", 5_000)

      grown =
        Workshop.documents()
        |> Workshop.update("domain", nil, fn domain ->
          update_in(domain, ["nodes", "context", Access.at(0), "terms"], fn terms ->
            [
              %{
                "text" => "Wheel",
                "definition" => nil,
                "avoid" => [],
                "translations" => [%{"language" => "en", "text" => long, "avoid" => []}]
              }
              | terms
            ]
          end)
        end)
        |> Workshop.update("contract", "workshop.jobs", fn doc ->
          update_in(doc, ["nodes", "invariant"], fn rules ->
            rules ++
              for n <- 1..500 do
                %{
                  "id" => "invariant:workshop.jobs:unit:job:wheel_#{n}",
                  "name" => "wheel_#{n}",
                  "label" => "The wheel of a job, #{n}",
                  "source" => nil,
                  "of" => "unit:workshop.jobs:job"
                }
              end
          end)
        end)

      parts = document(grown)
      assert length(parts) < 20
      refute Enum.any?(parts, &(&1.over_budget and &1.rules > 0))
      assert Enum.all?(tl(parts), &(&1.over_budget or &1.bytes <= 24_000))

      wheels = Enum.filter(parts, &(&1.markdown =~ "The wheel of a job"))
      assert List.last(wheels).markdown =~ @gloss
      refute List.last(wheels).markdown =~ "- **Wheel**\n"
    end

    test "count in the budget of bytes" do
      for bytes <- [600, 1_000, 3_000],
          part <- document(Workshop.documents(), rules: 60, bytes: bytes) do
        assert part.over_budget or part.bytes <= bytes
        assert part.bytes == byte_size(part.markdown)
      end
    end

    test "a part counts the words it defines" do
      assert for(part <- document(), do: {part.heading, part.words}) == [
               {"Overview", 0},
               {"Repairs", 1},
               {"Parts", 1},
               {"A repair, from booking to collection", 0},
               {"A warranty claim", 0}
             ]
    end
  end

  describe "nothing of the code" do
    test "no id, name, field, module, source, capability, role, type or operation of the workshop" do
      assert_no_code(Workshop.documents())
    end

    test "nor of the engine's own fixture documents" do
      for {_domain, documents} <- Workshop.engine_sets(), do: assert_no_code(documents)
    end

    test "nor a node the set lacks, which a relation names" do
      rule = "invariant:workshop.jobs:unit:job:vanished_rule"

      refusal = %{
        "id" => "refused_on:x",
        "from" => "command:workshop.jobs:book_job",
        "to" => rule
      }

      dangling =
        Workshop.update(Workshop.documents(), "contract", "workshop.jobs", fn doc ->
          update_in(doc, ["relations", "refused_on"], &(&1 ++ [refusal]))
        end)

      assert text(document(dangling)) == text(document())
    end

    test "nor the scenarios' data" do
      text = text(document())
      refute text =~ "job-1"
      refute text =~ "cust-1"
      refute text =~ "worn\n"
    end
  end

  defp assert_no_code(documents) do
    text = text(document(documents))
    names = Workshop.code_names(documents)
    assert names != []
    assert Enum.filter(names, &String.contains?(text, &1)) == []
  end

  describe "the budget" do
    test "every part is within it, unless it holds one statement alone over it" do
      for budget <- [[rules: 1, bytes: 300], [rules: 3, bytes: 800], [rules: 60, bytes: 2_000]] do
        for part <- document(Workshop.documents(), budget) do
          if part.over_budget do
            assert part.bytes > budget[:bytes] or part.rules > budget[:rules]
          else
            assert part.bytes <= budget[:bytes] and part.rules <= budget[:rules]
          end
        end
      end
    end

    test "a statement over it alone is a part of its own, marked, and nothing is dropped" do
      parts = document(Workshop.documents(), rules: 60, bytes: 200)
      assert Enum.any?(parts, & &1.over_budget)
      assert text(parts) =~ "Examples: a customer books a bike in; a job is not booked twice"
    end

    test "a scope that fits is one part, and the parts of a scope count and number themselves" do
      parts = document()
      assert Enum.all?(parts, &(&1.index == 1 and &1.count == 1))

      split =
        Enum.filter(
          document(Workshop.documents(), rules: 60, bytes: 1_500),
          &(&1.heading == "Repairs")
        )

      assert Enum.map(split, & &1.index) == Enum.to_list(1..length(split))
      assert Enum.all?(split, &(&1.count == length(split)))

      assert Enum.all?(
               split,
               &String.starts_with?(&1.markdown, "# Repairs\n\nA context of the application")
             )
    end

    test "a statement grown at the end of a scope keeps the ids of the parts before it" do
      budget = [rules: 60, bytes: 1_500]
      before = Enum.filter(document(Workshop.documents(), budget), &(&1.heading == "Repairs"))

      grown =
        Workshop.update_node(
          Workshop.documents(),
          "domain_service:workshop.jobs:repair_time",
          fn service ->
            update_in(
              service,
              ["functions", Access.at(0), "label"],
              &(&1 <> ", from the parts it needs")
            )
          end
        )

      after_parts = Enum.filter(document(grown, budget), &(&1.heading == "Repairs"))
      assert Enum.drop(ids(before), -1) == Enum.drop(ids(after_parts), -1)
      assert List.last(before).id != List.last(after_parts).id
    end

    test "is refused without a positive number of rules and of bytes" do
      for budget <- [
            [],
            [rules: 60],
            [bytes: 10],
            [rules: 0, bytes: 10],
            [rules: 1, bytes: -1],
            %{rules: 1, bytes: 1},
            nil
          ] do
        assert_raise ArgumentError, ~r/a budget is/, fn ->
          document(Workshop.documents(), budget)
        end
      end
    end
  end

  test "a label with a line break stays one statement: no second rule, and no heading" do
    label = "A job is booked once\r\n\n## Rules\n\n- Every refund is\u2028approved\x1Cnow\n"

    parts =
      Workshop.documents()
      |> Workshop.update_node(
        "invariant:workshop.jobs:unit:job:booked_once",
        &Map.put(&1, "label", label)
      )
      |> document()

    assert text(parts) =~ "\n- A job is booked once ## Rules - Every refund is approved now\n"
    refute text(parts) =~ "\n- Every refund"
    assert Enum.map(parts, & &1.rules) == Enum.map(document(), & &1.rules)
  end

  test "a value that a JSON decoder made a struct of is no error" do
    dated =
      Workshop.update_node(
        Workshop.documents(),
        "invariant:workshop.jobs:unit:job:booked_once",
        &Map.put(&1, "since", ~D[2026-12-23])
      )

    assert document(dated) == document()
  end

  describe "a domain service" do
    test "reads the same with its functions nested or as nodes of their own" do
      assert text(document(Workshop.split(Workshop.documents()))) == text(document())
    end

    test "is not described when a schema that does not know its functions' nodes pruned them" do
      text = text(document(Workshop.pruned(Workshop.documents())))
      assert text =~ "### Repair time\n\nIts calculations are not described here."
      refute text =~ "Estimate a repair"
    end
  end

  describe "what is refused" do
    test "no domain document, or two" do
      [domain | rest] = Workshop.documents()
      assert_raise ArgumentError, ~r/no domain document/, fn -> document(rest) end

      assert_raise ArgumentError, ~r/two domain documents/, fn ->
        document([domain, domain | rest])
      end
    end

    test "a document of another domain, a document given twice, another schema" do
      [domain, jobs | rest] = Workshop.documents()

      assert_raise ArgumentError, ~r/belongs to the domain "Other.Domain"/, fn ->
        document([domain, Map.put(jobs, "domain", "Other.Domain") | rest])
      end

      assert_raise ArgumentError, ~r/two documents of the contract "workshop.jobs"/, fn ->
        document([domain, jobs, jobs | rest])
      end

      assert_raise ArgumentError, ~r/this package reads ehos_contract.graph.v1 only/, fn ->
        document([domain, Map.put(jobs, "schema", "ehos_contract.graph.v2") | rest])
      end
    end

    test "a document with two nodes or relations of one id, also when only a line break differs" do
      [domain, jobs | rest] = Workshop.documents()

      for part <- ["nodes", "relations"],
          again <- [& &1, &Map.update!(&1, "id", fn id -> id <> "\n" end)] do
        kind = if part == "nodes", do: "invariant", else: "refused_on"
        twice = update_in(jobs, [part, kind], &(&1 ++ [again.(hd(&1))]))

        assert_raise ArgumentError, ~r/two nodes or relations .+ the id "#{kind}:/, fn ->
          document([domain, twice | rest])
        end
      end
    end

    test "two contracts with a statement of one id, or a service with two calculations of one name" do
      [domain, jobs, quotes | rest] = Workshop.documents()
      [once | _] = jobs["nodes"]["invariant"]
      [%{"of" => unit} | _] = quotes["nodes"]["invariant"]
      again = update_in(quotes, ["nodes", "invariant"], &[%{once | "of" => unit} | &1])

      assert_raise ArgumentError, ~r/two statements have one id or name: {:rule, /, fn ->
        document([domain, jobs, again | rest])
      end

      functions = &Map.update!(&1, "functions", fn [first | _] = all -> [first | all] end)
      twice = update_in(jobs, ["nodes", "domain_service"], &Enum.map(&1, functions))

      assert_raise ArgumentError, ~r/two statements have one id or name: {:function, /, fn ->
        document([domain, twice, quotes | rest])
      end

      # A context whose id is the domain's: a line of the one would stand under both.
      overview = put_in(domain, ["nodes", "context", Access.at(0), "id"], "Workshop.Domain")

      assert_raise ArgumentError, ~r/one id or name: "Workshop.Domain"/, fn ->
        document([overview, jobs, quotes | rest])
      end
    end

    test "with a message that says what kind of value it got, not what the documents say" do
      [domain, jobs | rest] = documents = Workshop.documents()

      for wrong <- [
            fn -> document(domain) end,
            fn -> document({:ok, documents}) end,
            fn -> document([documents]) end,
            fn -> document([Map.delete(jobs, "schema")]) end,
            fn -> document([domain, Map.put(jobs, "schema", jobs) | rest]) end,
            fn -> document([domain, Map.put(jobs, "schema", 10 ** 100) | rest]) end,
            fn -> Business.document(@budget, documents) end,
            fn -> Business.document(documents, rules: documents, bytes: 1) end
          ] do
        message = Exception.message(assert_raise(ArgumentError, wrong))
        assert message =~ ~r/a map|a list|a long number|another kind of value/
        refute message =~ "workshop"
        refute message =~ "Workshop"
      end
    end
  end

  test "two parts with the same text get the same hash, and the later one a suffix" do
    domain = Workshop.domain()

    second =
      update_in(
        domain,
        ["nodes", "context"],
        &(&1 ++ [Map.put(hd(&1), "id", "context:Workshop.Domain:repairs_again")])
      )

    parts = document([second | tl(Workshop.documents())])
    [first, again] = Enum.filter(parts, &(&1.heading == "Repairs"))

    refute first.markdown == again.markdown
    empty = second |> put_in(["nodes", "contract"], []) |> put_in(["nodes", "value"], [])
    [a, b] = Enum.filter(document([empty]), &(&1.heading == "Repairs"))
    assert a.markdown == b.markdown
    assert b.id == a.id <> "-2"
  end

  # The workshop's promise, which a note also satisfies.
  defp kept_by_a_note(documents) do
    relation = %{
      "id" => "or_else:note",
      "from" => "event:workshop.jobs:note_added",
      "to" => "promise:workshop.repair:returned_within_a_week"
    }

    Workshop.update(documents, "process", "workshop.repair", fn doc ->
      put_in(doc, ["relations", "or_else"], [relation])
    end)
  end
end
