defmodule EhosContract.EiMarksTest do
  @moduledoc """
  What a read model, its row fields and a domain value say EHOS's reader takes (#808):
  `ei:`, `title:` and `date:` are in the model only where they are written, only a read model's
  row field takes `ei:` among the fields (F11), and none of them moves a version, a
  digest or a text digest, so writing one rebuilds no read model.
  """

  use EhosContract.DslCase, async: false

  # Line 4 of the file is the first line of the body: the command's field is at line 8,
  # and the decided event's at 12.
  defp body(command \\ "", event \\ "", read_model \\ "", row \\ "", data \\ "a") do
    """
      aggregate :visit, "Visit" do
        identity :visit_id

        command :close_visit, "Closing a visit", by: :reception, emits: :visit_closed do
          field :ei, :string#{command}
        end

        event :visit_closed, "Visit closed" do
          field :ei, :string#{event}
        end
      end

      read_model :closed_visits, "Closed visits", projects: :visit_closed,
        table: "closed_visits", key: [:visit_id]#{read_model} do
        field :visit_id, :id
        field :note, :string#{row}
      end

      scenario "closed" do
        command :close_visit, %{visit_id: "v-1", ei: "#{data}"}
        expect :visit_closed, %{visit_id: "v-1", ei: "#{data}"}
      end
    """
  end

  defp digests(model), do: Map.take(model, [:version, :digests, :text_digest, :text_digests])

  describe "F11: only a read model's row field says what leaves" do
    test "a command's field and an event's are refused, each at its line" do
      message = refuse_contract("EiOffRow", body(", ei: :blocked", ", ei: :allowed"))

      assert message =~
               "F11: command :close_visit, field :ei says ei: :blocked, and only a read " <>
                 "model's row field says what leaves for EHOS's reader; nothing reads it " <>
                 "here (ei_off_row.ex:8)"

      assert message =~ "F11: event :visit_closed, field :ei says ei: :allowed"
      assert message =~ "(ei_off_row.ex:12)"
    end

    test "control: a row field takes each of its three marks" do
      for mark <- [:blocked, :allowed, :ehos_person] do
        name = "EiOnRow#{Macro.camelize(to_string(mark))}"
        model = compile_contract(name, body("", "", "", ", ei: #{inspect(mark)}"))
        [read_model] = model.read_models
        assert Enum.find(read_model.fields, &(&1.name == :note)).ei == mark
      end
    end
  end

  describe "the marks in the model" do
    test "are kept only where they are written" do
      model =
        compile_contract(
          "EiWritten",
          body("", "", ", ei: :document, title: :note, date: :note", ", ei: :allowed")
        )

      [read_model] = model.read_models
      assert read_model.ei == :document
      assert read_model.title == :note
      assert read_model.date == :note

      for mark <- [:rows, :transcript] do
        name = "EiRead#{Macro.camelize(to_string(mark))}"
        model = compile_contract(name, body("", "", ", ei: #{inspect(mark)}"))
        assert [%{ei: ^mark}] = model.read_models
      end

      unmarked = compile_contract("EiUnwritten", body())
      [plain] = unmarked.read_models
      refute Map.has_key?(plain, :ei)
      refute Map.has_key?(plain, :title)
      refute Map.has_key?(plain, :date)
      refute Enum.any?(plain.fields, &Map.has_key?(&1, :ei))
    end

    test "of a read model say how it leaves, and none says that it stays: that is no mark" do
      message = refuse_contract("EiReadBlocked", body("", "", ", ei: :blocked"))
      assert message =~ "expected one of [:rows, :document, :transcript]"
    end

    test "move no version, digest or text digest of the contract" do
      plain = compile_contract("EiDigestPlain", body(), id: "clinic.ei_digest")

      marked =
        compile_contract(
          "EiDigestMarked",
          body("", "", ", ei: :document, title: :note, date: :note", ", ei: :ehos_person"),
          id: "clinic.ei_digest"
        )

      speech =
        compile_contract("EiDigestTranscript", body("", "", ", ei: :transcript, title: :note"),
          id: "clinic.ei_digest"
        )

      rows =
        compile_contract("EiDigestRows", body("", "", ", ei: :rows", ", ei: :blocked"),
          id: "clinic.ei_digest"
        )

      assert digests(marked) == digests(plain)
      assert digests(speech) == digests(plain)
      assert digests(rows) == digests(plain)
    end

    test "control: a scenario's data under a field named ei still moves its digest" do
      a = compile_contract("EiDataA", body(), id: "clinic.ei_data")
      b = compile_contract("EiDataB", body("", "", "", "", "b"), id: "clinic.ei_data")

      refute a.digests["scenario:*"] == b.digests["scenario:*"]
      assert a.digests["read_model:closed_visits"] == b.digests["read_model:closed_visits"]
    end
  end

  describe "a domain value's mark" do
    defp domain(name, option) do
      """
      defmodule EhosContract.EiMarksTest.#{name} do
        use EhosContract.Domain, name: :ei_marks, language: :en

        value :note_text, :string#{option}
      end
      """
    end

    test "is kept only where it is written, and moves no version or digest" do
      compile(domain("Plain", ""), "plain.ex")
      compile(domain("Blocked", ", ei: :blocked"), "blocked.ex")

      fetch = &EhosContract.Model.fetch(Module.concat(EhosContract.EiMarksTest, &1))
      plain = fetch.(Plain)
      blocked = fetch.(Blocked)

      assert [%{ei: :blocked}] = blocked.values
      refute Enum.any?(plain.values, &Map.has_key?(&1, :ei))
      assert digests(blocked) == digests(plain)
    end
  end
end
