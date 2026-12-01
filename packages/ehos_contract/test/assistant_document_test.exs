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

  # A platform reads documents it did not write: the schema holds every input and output to
  # what this library writes, closed, with no reference out of the document.
  test "the schema refuses an input that is open, or that refers outside the document" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    [command | _] = decoded()["capabilities"]

    open = put_in(command, ["input", "additionalProperties"], true)

    remote =
      put_in(command, ["input", "properties", "patient"], %{"$ref" => "https://example.com/s"})

    nested = put_in(command, ["input", "properties", "patient", "$id"], "https://example.com/s")

    for capability <- [open, remote, nested] do
      document = Map.put(decoded(), "capabilities", [capability])
      assert {:error, _} = JSV.validate(document, schema), inspect(capability["input"])
    end
  end

  # The input is what `EhosContract.call/3` reads: a request of exactly its required fields is
  # whole, and a field it leaves out is one a request may not send.
  test "each input is what a request may send, as EhosContract.Form reads it" do
    for %{"capability" => capability, "kind" => kind, "input" => input} <-
          decoded()["capabilities"] do
      params = Map.new(input["required"], &{&1, sample(input["properties"][&1])})
      kind = String.to_existing_atom(kind)

      changeset = EhosContract.Form.changeset({kind, capability}, params, contracts: [@contract])
      assert changeset.valid?, "#{capability}: #{inspect(changeset.errors)}"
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
