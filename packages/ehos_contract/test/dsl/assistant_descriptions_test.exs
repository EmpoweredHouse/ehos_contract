defmodule EhosContract.AssistantDescriptionsTest do
  @moduledoc """
  #715: **a description an assistant takes** (E5). The assistant document carries every
  description it reaches, so each is bounded as guidance is, in code points, when its
  module compiles: on a command, a query, an event, and in the `use` of a contract and a
  process module.
  """

  use EhosContract.DslCase, async: true

  @over String.duplicate("a", 501)
  # 300 letters, each an "a" and a combining ogonek: 600 code points.
  @decomposed String.duplicate("a\u0328", 300)

  @process """
    correlate :visit_id

    stage :departure, include: [{Clinic.Scheduling, :visit_completed}]

    ends_on :visit_completed
  """

  defp body(described) do
    {command, query, event} = {described[:command], described[:query], described[:event]}

    """
      aggregate :visit, "Visit" do
        identity :visit_id
        command :close_visit, "Close", by: :reception, emits: :closed, description: #{inspect(command)}
        event :closed, "Closed", description: #{inspect(event)} do
          field :clinic_id, :id
        end
      end

      read_model :closed_visits, "Closed visits", projects: :closed do
        field :clinic_id, :id
      end

      query :closed_in_clinic, "Closed in the clinic", reads: :closed_visits, by: :reception, description: #{inspect(query)} do
        param :clinic_id, :id
        scope :clinic_id
      end
    """
  end

  defp described(over), do: Keyword.merge([command: "C.", query: "Q.", event: "E."], over)

  describe "E5: a description longer than 500 code points" do
    test "on a command, a query and an event, each at its declaration" do
      for {kind, name, line} <- [
            {:command, ":close_visit", 6},
            {:query, ":closed_in_clinic", 16},
            {:event, ":closed", 7}
          ] do
        module = "LongDescription#{Macro.camelize(Atom.to_string(kind))}"

        assert_refused(
          contract(module, body(described([{kind, @over}]))),
          "#{Macro.underscore(module)}.ex",
          "E5: #{kind} #{name} has a description of 501 code points; an assistant takes " <>
            "at most 500",
          line
        )
      end
    end

    test "in a contract's use" do
      source =
        module_source("LongContractDescription", body(described([])), description: @over)

      assert_refused(
        source,
        "long_contract_description.ex",
        "E5: the contract has a description of 501 code points",
        2
      )
    end

    test "in a process module's use" do
      assert_refused(
        process_module("LongProcessDescription", @process, description: @over),
        "long_process_description.ex",
        "E5: the process has a description of 501 code points",
        2
      )
    end

    # JSON Schema's `maxLength` counts code points: a description counted in graphemes
    # would pass here and fail the document's schema.
    test "counted in code points, as the schema counts them" do
      assert_refused(
        contract("DecomposedDescription", body(described(command: @decomposed))),
        "decomposed_description.ex",
        "E5: command :close_visit has a description of 600 code points",
        6
      )
    end

    test "control: 500 code points in each place compile" do
      at_most = String.duplicate("a", 500)
      described = described(command: at_most, query: at_most, event: at_most)

      compile(
        module_source("AtMostDescriptions", body(described), description: at_most),
        "at_most_descriptions.ex"
      )

      assert compile_process("AtMostProcessDescription", @process, description: at_most).description ==
               at_most
    end
  end

  defp module_source(name, body, description: description) do
    """
    defmodule EhosContract.Fixtures.#{name} do
      use EhosContract.Contract, domain: Clinic, context: :settlement, id: "clinic.#{contract_name(name)}", description: #{inspect(description)}

    #{body}
    end
    """
  end
end
