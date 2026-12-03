defmodule EhosContract.AssistantDocumentTest do
  @moduledoc """
  #713: **the assistant document**, `ehos.assistant/v1`: what an application opens to an
  assistant, each capability with its schemas, and every contract and process with its
  description. It holds to its JSON Schema, and the same declarations give the same bytes.
  """

  use EhosContract.DslCase, async: false

  alias EhosContract.Assistant.Document

  @domain EhosContract.Fixtures.AssistDocClinic
  @contract EhosContract.Fixtures.AssistDocVisits
  @hidden EhosContract.Fixtures.AssistDocHidden
  @process EhosContract.Fixtures.AssistDocVisit
  @shapes EhosContract.Fixtures.AssistDocShapes

  setup_all do
    compile(
      """
      defmodule #{inspect(@domain)} do
        use EhosContract.Domain, name: :doc, language: :en

        @behaviour EhosContract.Assistant

        context :visits, "Visits", subdomain: :core
        actor :reception, :human, "Reception"

        subdomain :core, "Core", type: :core

        @impl EhosContract.Assistant
        def exposure(_capability), do: :listed
      end
      """,
      "assist_doc_clinic.ex"
    )

    compile(visits_source(), "assist_doc_visits.ex")

    # The other shapes a field takes, for the schema: an enum, a list, an optional field,
    # another unit's identity, and a query that answers one row.
    compile(
      """
      defmodule #{inspect(@shapes)} do
        use EhosContract.Contract, domain: #{inspect(@domain)}, context: :visits, id: "doc.shapes"

        @behaviour EhosContract.Assistant

        aggregate :room, "Room" do
          identity :room_id

          command :prepare_room, "Prepare a room", by: :reception, emits: :room_prepared do
            field :kind, {:enum, [:exam, :surgery]}
            field :tools, {:list, :string}
            field :note, :string, optional: true
            field :visit_id, {:id, :visit}
            field :count, :integer
            field :on, :date
          end

          event :room_prepared, "Room prepared" do
            field :kind, {:enum, [:exam, :surgery]}
          end
        end

        read_model :rooms, "Rooms", projects: :room_prepared do
          field :room_id, :id
          field :kind, {:enum, [:exam, :surgery]}
          field :note, :string, optional: true
        end

        query :room, "A room", reads: :rooms, by: :reception, returns: :one do
          param :room_id, :id
        end

        @impl EhosContract.Assistant
        def exposure(_capability), do: :listed
      end
      """,
      "assist_doc_shapes.ex"
    )

    compile(
      """
      defmodule #{inspect(@hidden)} do
        use EhosContract.Contract, domain: #{inspect(@domain)}, context: :visits, id: "doc.hidden"

        @behaviour EhosContract.Assistant

        aggregate :note, "Note" do
          identity :note_id
          command :write_note, "Write a note", by: :reception, emits: :note_written
          event :note_written, "Note written"
        end

        @impl EhosContract.Assistant
        def exposure(_capability), do: :hidden
      end
      """,
      "assist_doc_hidden.ex"
    )

    compile(
      """
      defmodule #{inspect(@process)} do
        use EhosContract.Process,
          id: "doc.visit",
          domain: #{inspect(@domain)},
          label: "A visit",
          description: "A patient's visit, from booking to arrival."

        correlate :visit_id

        stage :booking, include: [{#{inspect(@contract)}, [:visit_booked, :patient_arrived]}]
      end
      """,
      "assist_doc_visit.ex"
    )

    :ok
  end

  defp visits_source do
    """
    defmodule #{inspect(@contract)} do
      use EhosContract.Contract,
        domain: #{inspect(@domain)},
        context: :visits,
        id: "doc.visits",
        description: "Visits, from booking to arrival."

      @behaviour EhosContract.Assistant

      aggregate :visit, "Visit" do
        identity :visit_id, generated: :uuid

        command :book_visit, "Book a visit",
          description: "Books a visit for a patient.",
          by: :reception,
          emits: :visit_booked,
          creates: true do
          field :patient, :string
          field :desk, :string, supplied_by: :host
        end

        event :visit_booked, "Visit booked" do
          field :patient, :string
          field :desk, :string
        end

        event :patient_arrived, "Patient arrived", recorded_by: :reception do
          field :arrived_at, :timestamp
        end
      end

      read_model :visits, "Visits", projects: :visit_booked do
        field :visit_id, :id
        field :patient, :string
      end

      query :visits_of_patient, "Visits of a patient", reads: :visits, by: :reception do
        param :patient, :string
      end

      @impl EhosContract.Assistant
      def exposure(%EhosContract.Assistant.Capability{kind: :query}), do: :featured

      def exposure(_capability), do: :listed

      @impl EhosContract.Assistant
      def guidance(%EhosContract.Assistant.Capability{kind: :command}),
        do: "Ask for the patient's name."

      def guidance(_capability), do: nil

      @impl EhosContract.Assistant
      def confirm?(%EhosContract.Assistant.Capability{kind: :command}), do: true
      def confirm?(_capability), do: false
    end
    """
  end

  defp document, do: Document.build([@hidden, @contract], [@process])

  # As the platform reads it: through JSON.
  defp decoded, do: document() |> Document.encode() |> Jason.decode!()

  defp string(label \\ nil) do
    schema = %{"type" => "string", "x-ehos-contract-type" => "string"}
    if label, do: Map.put(schema, "title", label), else: schema
  end

  @id %{
    "type" => "string",
    "minLength" => 1,
    "maxLength" => 255,
    "x-ehos-contract-max-bytes" => 255,
    "x-ehos-contract-type" => "id"
  }

  test "each open capability, with its schemas, and every contract and process" do
    assert decoded() == %{
             "schema" => "ehos.assistant/v1",
             "capabilities" => [
               %{
                 "capability" => "doc.book_visit",
                 "contract" => "doc.visits",
                 "kind" => "command",
                 "name" => "book_visit",
                 "label" => "Book a visit",
                 "description" => "Books a visit for a patient.",
                 "guidance" => "Ask for the patient's name.",
                 "exposure" => "listed",
                 "opened_by" => "contract",
                 "confirm" => true,
                 "creates" => true,
                 # Without the identity the library generates, nor the field the host supplies.
                 "input" => %{
                   "type" => "object",
                   "properties" => %{"patient" => string()},
                   "required" => ["patient"],
                   "additionalProperties" => false
                 }
               },
               %{
                 "capability" => "doc.visits_of_patient",
                 "contract" => "doc.visits",
                 "kind" => "query",
                 "name" => "visits_of_patient",
                 "label" => "Visits of a patient",
                 "description" => nil,
                 "guidance" => nil,
                 "exposure" => "featured",
                 "opened_by" => "contract",
                 "confirm" => false,
                 "input" => %{
                   "type" => "object",
                   "properties" => %{"patient" => string()},
                   "required" => ["patient"],
                   "additionalProperties" => false
                 },
                 "output" => %{
                   "type" => "object",
                   "properties" => %{
                     "rows" => %{
                       "type" => "array",
                       "items" => %{
                         "type" => "object",
                         "properties" => %{"visit_id" => @id, "patient" => string()},
                         "required" => ["patient", "visit_id"],
                         "additionalProperties" => false
                       }
                     }
                   },
                   "required" => ["rows"],
                   "additionalProperties" => false
                 }
               },
               %{
                 "capability" => "doc.patient_arrived",
                 "contract" => "doc.visits",
                 "kind" => "record",
                 "name" => "patient_arrived",
                 "label" => "Patient arrived",
                 "description" => nil,
                 "guidance" => nil,
                 "exposure" => "listed",
                 "opened_by" => "contract",
                 "confirm" => false,
                 "input" => %{
                   "type" => "object",
                   "properties" => %{
                     "visit_id" => @id,
                     "arrived_at" => %{
                       "type" => "string",
                       "format" => "date-time",
                       "x-ehos-contract-type" => "timestamp"
                     }
                   },
                   "required" => ["arrived_at", "visit_id"],
                   "additionalProperties" => false
                 }
               }
             ],
             "contracts" => [
               %{
                 "id" => "doc.hidden",
                 "context" => "visits",
                 "context_label" => "Visits",
                 "description" => nil
               },
               %{
                 "id" => "doc.visits",
                 "context" => "visits",
                 "context_label" => "Visits",
                 "description" => "Visits, from booking to arrival."
               }
             ],
             "processes" => [
               %{
                 "id" => "doc.visit",
                 "label" => "A visit",
                 "description" => "A patient's visit, from booking to arrival."
               }
             ]
           }
  end

  test "the document holds to its JSON Schema" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()

    case JSV.validate(decoded(), schema) do
      {:ok, _valid} -> :ok
      {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
    end
  end

  test "every shape a field takes holds to the schema" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    decoded = Document.build([@shapes], []) |> Document.encode() |> Jason.decode!()

    assert Enum.map(decoded["capabilities"], & &1["capability"]) == [
             "doc.prepare_room",
             "doc.room"
           ]

    case JSV.validate(decoded, schema) do
      {:ok, _valid} -> :ok
      {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
    end
  end

  # A domain's name may hold "-", as `:"my-shop"`, and starts every capability and id.
  test "a domain whose name holds a hyphen writes a document that holds to the schema" do
    compile(
      """
      defmodule EhosContract.Fixtures.AssistDocHyphen do
        use EhosContract.Domain, name: :"my-shop", language: :en

        @behaviour EhosContract.Assistant

        context :orders, "Orders", subdomain: :core
        actor :clerk, :human, "Clerk"

        subdomain :core, "Core", type: :core

        @impl EhosContract.Assistant
        def exposure(_capability), do: :listed
      end

      defmodule EhosContract.Fixtures.AssistDocHyphenOrders do
        use EhosContract.Contract,
          domain: EhosContract.Fixtures.AssistDocHyphen,
          context: :orders,
          id: "my-shop.orders"

        aggregate :order, "Order" do
          identity :order_id
          command :place_order, "Place an order", by: :clerk, emits: :placed
          event :placed, "Placed"
        end
      end
      """,
      "assist_doc_hyphen.ex"
    )

    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()

    decoded =
      [EhosContract.Fixtures.AssistDocHyphenOrders]
      |> Document.build([])
      |> Document.encode()
      |> Jason.decode!()

    assert [%{"capability" => "my-shop.place_order"}] = decoded["capabilities"]

    case JSV.validate(decoded, schema) do
      {:ok, _valid} -> :ok
      {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
    end
  end

  # A platform reads documents it did not write: the schema holds every input and output to
  # what this library writes, closed, with no reference out of the document.
  test "the schema refuses an input that is open, or that refers outside the document" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    [command | _] = decoded()["capabilities"]

    field = fn schema -> put_in(command, ["input", "properties", "patient"], schema) end

    refused = [
      put_in(command, ["input", "additionalProperties"], true),
      field.(%{"$ref" => "https://example.com/s"}),
      put_in(command, ["input", "properties", "patient", "$id"], "https://example.com/s"),
      # A field with no type accepts anything; an object without its properties, or a list
      # without its items, is open.
      field.(%{}),
      field.(%{"properties" => %{}, "additionalProperties" => false}),
      field.(%{"type" => "object", "properties" => %{}}),
      field.(%{"type" => "array"}),
      field.(%{"anyOf" => []}),
      # An extension's value holds only what this library writes: a whole-document
      # dereferencer would fetch a reference anywhere.
      field.(%{"type" => "string", "x-ehos-contract-type" => %{"$ref" => "https://example.com"}}),
      field.(%{"type" => "string", "minLength" => -1}),
      field.(%{"type" => "string", "format" => "uri-reference"})
    ]

    for capability <- refused do
      document = Map.put(decoded(), "capabilities", [capability])
      assert {:error, _} = JSV.validate(document, schema), inspect(capability["input"])
    end
  end

  # The compiler refuses a field named twice and an enum that repeats a member or has none,
  # so the engine writes none of them; JSON Schema 2020-12's metaschema asks `required` to be
  # unique, and its specification says an `enum` SHOULD be unique and not empty.
  test "the schema refuses a required name or an enum member given twice, and an empty enum" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    [command | _] = decoded()["capabilities"]
    [name | _] = command["input"]["required"]

    field = fn schema -> put_in(command, ["input", "properties", "patient"], schema) end

    object = %{
      "type" => "object",
      "properties" => %{"a" => %{"type" => "string"}},
      "required" => ["a"],
      "additionalProperties" => false
    }

    # Each pair differs only in the repeat or the empty list, so a refusal is its own and no
    # other rule's.
    pairs = [
      {put_in(command, ["input", "required"], [name]),
       put_in(command, ["input", "required"], [name, name])},
      {field.(object), field.(%{object | "required" => ["a", "a"]})},
      {field.(%{"type" => "string", "enum" => ["exam"]}),
       field.(%{"type" => "string", "enum" => ["exam", "exam"]})},
      {field.(%{"type" => "string", "x-ehos-contract-type" => %{"enum" => ["exam"]}}),
       field.(%{"type" => "string", "x-ehos-contract-type" => %{"enum" => ["exam", "exam"]}})},
      {field.(%{"type" => "string", "enum" => ["exam"]}),
       field.(%{"type" => "string", "enum" => []})},
      {field.(%{"type" => "string", "x-ehos-contract-type" => %{"enum" => ["exam"]}}),
       field.(%{"type" => "string", "x-ehos-contract-type" => %{"enum" => []}})}
    ]

    for {accepted, refused} <- pairs do
      validate = &JSV.validate(Map.put(decoded(), "capabilities", [&1]), schema)
      assert {:ok, _} = validate.(accepted), inspect(accepted["input"])
      assert {:error, _} = validate.(refused), inspect(refused["input"])
    end
  end

  # #740: a validator that checks `uniqueItems` pair by pair is quadratic in a list's length,
  # so each list it holds is bounded at what the compiler admits (F1, F2, D3).
  test "the schema accepts 1024 required names or enum members, and refuses 1025" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    [command | _] = decoded()["capabilities"]
    field = fn schema -> put_in(command, ["input", "properties", "patient"], schema) end
    names = fn count -> for i <- 1..count, do: "f#{i}" end

    object =
      &%{
        "type" => "object",
        "properties" => %{},
        "required" => &1,
        "additionalProperties" => false
      }

    lists = [
      &put_in(command, ["input", "required"], &1),
      &field.(object.(&1)),
      &field.(%{"type" => "string", "enum" => &1}),
      &field.(%{"type" => "string", "x-ehos-contract-type" => %{"enum" => &1}})
    ]

    assert EhosContract.Domain.Rules.max_fields() == 1024
    assert EhosContract.Domain.Rules.max_members() == 1024

    for list <- lists do
      validate = &JSV.validate(Map.put(decoded(), "capabilities", [list.(names.(&1))]), schema)
      assert {:ok, _} = validate.(1024)
      assert {:error, _} = validate.(1025)
    end
  end

  # #755: `x-ehos-contract-type` nests one object per list, and a validator that recurses
  # through a `$ref` can run out of stack on a small document nested deep, so the schema
  # bounds the depth at what the compiler admits (F2, D3).
  test "the schema accepts an x-ehos-contract-type of 8 nested lists, and refuses 9" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    [command | _] = decoded()["capabilities"]

    nested = fn depth, leaf ->
      Enum.reduce(List.duplicate("list", depth), leaf, &%{&1 => &2})
    end

    assert EhosContract.Domain.Rules.max_list_depth() == 8

    for leaf <- ["string", %{"id" => "patient"}, %{"enum" => ["exam"]}] do
      validate = fn depth ->
        field = %{"type" => "string", "x-ehos-contract-type" => nested.(depth, leaf)}
        capability = put_in(command, ["input", "properties", "patient"], field)
        JSV.validate(Map.put(decoded(), "capabilities", [capability]), schema)
      end

      for depth <- 0..8,
          do: assert({:ok, _} = validate.(depth), "#{depth} lists of #{inspect(leaf)}")

      assert {:error, _} = validate.(9)
    end
  end

  # #763: a field's schema holds others through `items`, `anyOf` and `properties`, and a
  # validator that recurses through a `$ref` can run out of stack on a small document
  # nested deep, so the schema bounds the depth at what the compiler admits (D3).
  test "the schema accepts a field's schema of 31 levels, and refuses 32, down each path" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    [command | _] = decoded()["capabilities"]
    leaf = %{"type" => "string"}

    paths = [
      fn inner -> %{"type" => "array", "items" => inner} end,
      fn inner -> %{"anyOf" => [inner, %{"type" => "null"}]} end,
      fn inner ->
        %{
          "type" => "object",
          "properties" => %{"a" => inner},
          "required" => ["a"],
          "additionalProperties" => false
        }
      end
    ]

    for wrap <- paths do
      validate = fn levels ->
        field = Enum.reduce(List.duplicate(wrap, levels - 1), leaf, & &1.(&2))
        capability = put_in(command, ["input", "properties", "patient"], field)
        JSV.validate(Map.put(decoded(), "capabilities", [capability]), schema)
      end

      assert {:ok, _} = validate.(31)
      assert {:error, _} = validate.(32)
    end
  end

  # #763: a validator of a draft before 2019-09 ignores the keywords beside a `$ref`, and would
  # keep no bound on a level that said its own beside one; `allOf` means the same in each draft.
  # A description beside one only annotates.
  test "no $ref in the schema has a keyword that validates beside it" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!()

    beside = fn beside, node ->
      own =
        if is_map(node) and Map.has_key?(node, "$ref") and
             Map.keys(node) -- ["$ref", "description"] != [],
           do: [node],
           else: []

      children = if is_map(node), do: Map.values(node), else: List.wrap(node)

      own ++
        Enum.flat_map(children, &if(is_map(&1) or is_list(&1), do: beside.(beside, &1), else: []))
    end

    assert beside.(beside, schema) == []
  end

  # #763: the deepest schema the engine writes is a query's answer: 2 levels for the answer
  # and its row, 1 for a field that may be null, 8 lists, and a value of 20 levels.
  test "the deepest field's schema the compiler admits is 31 levels, and the schema takes it" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    [command | _] = decoded()["capabilities"]
    lists = fn depth, inner -> Enum.reduce(1..depth//1, inner, fn _, i -> "{:list, #{i}}" end) end

    assert EhosContract.Domain.Rules.max_value_depth() == 20

    compile(
      """
      defmodule EhosContract.Fixtures.AssistDocDeepest do
        use EhosContract.Domain, name: :deep, language: :en

        value :row, #{lists.(8, ":string")}
        value :table, #{lists.(8, ":row")}

        value :cell do
          field :mark, {:list, :table}, optional: true
        end

        value :sheet, :cell

        subdomain :core, "Core", type: :core
      end
      """,
      "assist_doc_deepest.ex"
    )

    field = %{
      name: :sheet,
      type: Code.eval_string(lists.(8, ":sheet")) |> elem(0),
      optional: true
    }

    answer =
      EhosContract.OpenAPI.query_answer(
        %{returns: :one},
        %{fields: [field]},
        EhosContract.Fixtures.AssistDocDeepest
      )

    depth = fn depth, node ->
      children =
        Enum.concat([
          node |> Map.get("properties", %{}) |> Map.values(),
          node |> Map.get("anyOf", []),
          node |> Map.get("items") |> List.wrap()
        ])

      1 + Enum.reduce(children, 0, &max(&2, depth.(depth, &1)))
    end

    assert depth.(depth, answer["properties"]["row"]) == 31

    query = %{
      command
      | "kind" => "query",
        "confirm" => false,
        "input" => put_in(command["input"], ["properties"], %{})
    }

    query = query |> Map.delete("creates") |> Map.put("output", answer)
    query = put_in(query, ["input", "required"], [])
    assert {:ok, _} = JSV.validate(Map.put(decoded(), "capabilities", [query]), schema)
  end

  # #755: what the schema cannot bound itself, the platform that reads a document does, and
  # the description names it.
  test "the schema's description names what the platform bounds" do
    description =
      Document.schema_path() |> File.read!() |> Jason.decode!() |> Map.fetch!("description")

    for bound <- [
          "the document's size in bytes",
          "context_label",
          "the number of fields, capabilities, contracts and processes"
        ] do
      assert description =~ bound
    end
  end

  # #717: `$` in a pattern is the end of the input in ECMA-262, and also the place before a
  # final newline in PCRE (JSV) and Python, and before a final "\r", U+0085, U+2028 or U+2029
  # in Java; the schema refuses every character outside a name's set besides, so that each
  # validator reads the same names. An id is what the engine's id admits (D11): no
  # version segment, at most 100 bytes. A description is at most 500 code points (E5, #715).
  test "the schema refuses a name, an id or a description the engine never writes" do
    schema_json = Document.schema_path() |> File.read!() |> Jason.decode!()
    schema = JSV.build!(schema_json)
    document = decoded()
    [command | _] = document["capabilities"]
    [contract | _] = document["contracts"]
    [process | _] = document["processes"]

    long_id = "doc." <> String.duplicate("a", 97)
    over = String.duplicate("a", 501)

    refused = [
      {"capabilities", Map.put(command, "capability", command["capability"] <> "\n")},
      {"capabilities", Map.put(command, "name", command["name"] <> "\n")},
      {"capabilities", Map.put(command, "contract", command["contract"] <> "\n")},
      {"capabilities", Map.put(command, "contract", "doc.v1")},
      # Java's `$` also matches before a final "\r", U+0085, U+2028 or U+2029.
      {"capabilities", Map.put(command, "name", command["name"] <> "\r")},
      {"capabilities", Map.put(command, "name", command["name"] <> "\u2028")},
      {"capabilities", Map.put(command, "capability", command["capability"] <> "\u0085")},
      {"capabilities", Map.put(command, "name", String.duplicate("a", 256))},
      {"capabilities", put_in(command, ["input", "properties"], %{"patient\n" => string()})},
      {"capabilities", put_in(command, ["input", "required"], ["patient\r"])},
      {"capabilities",
       put_in(command, ["input", "properties", "patient", "x-ehos-contract-subject"], "x\n")},
      {"capabilities", Map.put(command, "description", over)},
      {"capabilities",
       put_in(command, ["input", "properties", "patient", "x-ehos-contract-type"], "string\n")},
      {"contracts", Map.put(contract, "id", contract["id"] <> "\n")},
      {"contracts", Map.put(contract, "id", "doc.visits.v2")},
      {"contracts", Map.put(contract, "id", "v1.visits")},
      {"contracts", Map.put(contract, "id", long_id)},
      {"contracts", Map.put(contract, "context", contract["context"] <> "\n")},
      {"contracts", Map.put(contract, "description", over)},
      {"processes", Map.put(process, "id", "doc.v10.visit")},
      {"processes", Map.put(process, "description", over)}
    ]

    assert byte_size(long_id) == 101

    for {key, entry} <- refused do
      assert {:error, _} = JSV.validate(Map.put(document, key, [entry]), schema),
             inspect(entry)
    end

    # What the engine's id admits beside a version: a segment that only starts like one,
    # 100 bytes, and a description of 500 code points, each "ą" precomposed.
    accepted = [
      {"contracts", Map.put(contract, "id", "doc.v0")},
      {"contracts", Map.put(contract, "id", "doc.v01.vat")},
      {"contracts", Map.put(contract, "id", "doc.v1x")},
      {"contracts", Map.put(contract, "id", String.slice(long_id, 0, 100))},
      {"contracts", Map.put(contract, "description", String.duplicate("\u0105", 500))},
      {"capabilities", Map.put(command, "name", String.duplicate("a", 255))},
      {"capabilities",
       put_in(command, ["input", "properties"], %{String.duplicate("a", 255) => string()})}
    ]

    # JSV is PCRE, whose `$` refuses Java's terminators anyway: the `not` beside each pattern
    # is what refuses them in Java, so each `not` is asked about each on its own.
    # A name has no dot, so its probe is `doc_a`; each base alone passes its `not`.
    nots = [
      {schema_json["$defs"]["name"]["not"], "doc_a"},
      {schema_json["$defs"]["capability"]["properties"]["capability"]["not"], "doc.a"},
      {schema_json["$defs"]["id"]["not"], "doc.a"}
    ]

    for {not_schema, base} <- nots do
      assert {:error, _} = JSV.validate(base, JSV.build!(not_schema)), inspect(not_schema)

      for terminator <- ["\n", "\r", "\u0085", "\u2028", "\u2029"] do
        assert {:ok, _} = JSV.validate(base <> terminator, JSV.build!(not_schema)),
               inspect({not_schema, terminator})
      end
    end

    for {key, entry} <- accepted do
      case JSV.validate(Map.put(document, key, [entry]), schema) do
        {:ok, _valid} -> :ok
        {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
      end
    end

    for id <- ["doc.v0", "doc.v01.vat", "doc.v1x", String.slice(long_id, 0, 100)] do
      assert EhosContract.Contract.Rules.Boundaries.id_form(%{value: id, at: nil}, "contract") ==
               [],
             id
    end

    for id <- ["doc.v1", "doc.visits.v2", "v1.visits", "doc.v10.visit", long_id] do
      refute EhosContract.Contract.Rules.Boundaries.id_form(%{value: id, at: nil}, "contract") ==
               [],
             id
    end
  end

  # The input is what `EhosContract.call/3` reads: a request of exactly its required fields is
  # whole, and a field it leaves out is one a request may not send.
  test "each input is what a request may send, as EhosContract.Form reads it" do
    for %{"capability" => capability, "kind" => kind, "input" => input} <-
          decoded()["capabilities"] do
      kind = String.to_existing_atom(kind)

      # Its required fields alone, and then every field it offers: a field the engine gives
      # in place of the caller, offered by mistake, is refused by Form.
      for names <- [input["required"], Map.keys(input["properties"])] do
        params = Map.new(names, &{&1, sample(input["properties"][&1])})

        changeset =
          EhosContract.Form.changeset({kind, capability}, params, contracts: [@contract])

        assert changeset.valid?, "#{capability}, #{inspect(names)}: #{inspect(changeset.errors)}"
      end
    end
  end

  defp sample(%{"format" => "date-time"}), do: "2026-12-01T10:00:00Z"
  defp sample(%{"type" => "string"}), do: "v-1"

  test "the same declarations give the same bytes, whatever order the modules come in" do
    assert Document.encode(document(), pretty: true) ==
             Document.encode(Document.build([@contract, @hidden], [@process]), pretty: true)
  end

  test "a description is in the model, and not in its version" do
    model = EhosContract.Model.fetch(@contract)

    assert model.description == "Visits, from booking to arrival."

    assert Enum.find(model.commands, &(&1.name == :book_visit)).description ==
             "Books a visit for a patient."

    refute Map.has_key?(Enum.find(model.queries, &(&1.name == :visits_of_patient)), :description)
    assert EhosContract.Model.fetch(@process).description =~ "A patient's visit"

    agreement = EhosContract.Digest.agreement(model)
    refute Map.has_key?(agreement, :description)
  end

  # The same contract with no description, under the same id: its version and every
  # declaration's digest are the agreement's, and the words alone differ.
  test "a description changes no version and no declaration's digest" do
    source =
      visits_source()
      |> String.replace("AssistDocVisits", "AssistDocVisitsBare")
      |> String.replace(~r/\n\s*description:\s*"[^"]*",/u, "")
      |> String.replace(~r/,\n\s*description:\s*"[^"]*"\n/u, "\n")

    refute source =~ "description:"
    compile(source, "assist_doc_visits_bare.ex")

    with_words = EhosContract.Model.fetch(@contract)
    bare = EhosContract.Model.fetch(EhosContract.Fixtures.AssistDocVisitsBare)

    assert bare.version == with_words.version
    assert bare.digests == with_words.digests
    refute bare.text_digest == with_words.text_digest
  end
end
