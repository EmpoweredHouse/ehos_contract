defmodule EhosContract.EiExportDocumentsTest do
  @moduledoc """
  A read model marked `ei: :document` or `ei: :transcript` read as documents through the
  export's door (#808): its title, its label, each field it sends with its label and type, an enum's
  value as its member's label, and a reference as the title of the document it refers
  to, unless the reference leaves as a pseudonym or the reader may not read that view.
  """

  use EhosContract.DataCase, async: false

  @moduletag :capture_log

  import Ecto.Query

  alias EhosContract.{Actor, Implementations, Subscription, SubscriptionRecord, Testing}
  alias ExportRig.Loans
  alias ExportRig.Loans.Commands.Lend

  @clerk Actor.credential("u-clerk", ["export_rig.lend"])
  @branches "export_rig.loans:read_model:branches"
  @borrowers "export_rig.loans:read_model:borrowers"

  defp reader(views \\ ["export_rig_loan_cards", "export_rig_branches"]),
    do: Actor.credential("recipient-1", ["ehos_export"], %{"ehos_export" => %{"view" => views}})

  defp lend(loan, borrower, branch \\ nil, branch_name \\ nil) do
    lend = %Lend{
      loan_id: loan,
      shelf: 1,
      borrower_id: borrower,
      name: "Anna",
      branch_id: branch,
      branch_name: branch_name
    }

    {:ok, _} = EhosContract.dispatch(Loans, lend, actor: @clerk)
  end

  defp documents(view, actor \\ reader(), extra \\ %{}) do
    input = Map.merge(%{"view" => view, "kind" => "documents"}, extra)
    EhosContract.call({:query, "ehos_export"}, input, actor: actor)
  end

  defp attribute(document, field),
    do: Enum.find(document["attributes"], &(&1["field"] == field))

  # ExportRig.Loans as an application compiled without the compiler :ehos_contract has
  # it, with `change` made to its read model `name`, which that compiler would refuse.
  # A model given as it is stands for its contract.
  defp uncompiled(name, change) do
    model = EhosContract.Model.fetch(Loans)

    %{
      model
      | read_models: Enum.map(model.read_models, &if(&1.name == name, do: change.(&1), else: &1))
    }
  end

  defp served(model, input, actor \\ reader()),
    do: EhosContract.call({:query, "ehos_export"}, input, actor: actor, contracts: [model])

  test "a read model of transcripts is read as one marked :document is, page for page" do
    lend("loan-1", "anna", "b-1", "North branch")
    lend("loan-2", "ben")

    speech = uncompiled(:loan_cards, &%{&1 | ei: :transcript})
    input = %{"view" => "export_rig_loan_cards", "kind" => "documents"}

    assert {:ok, %{documents: [_one, _two], format: format}} = page = served(speech, input)
    assert page == documents("export_rig_loan_cards")

    # So a cursor of the one goes on in the other.
    first = Map.put(input, "limit", "1")

    assert {:ok, %{next: next, format: ^format}} =
             documents("export_rig_loan_cards", reader(), %{"limit" => "1"})

    assert {:ok, %{documents: [_two], next: nil}} = served(speech, Map.put(first, "cursor", next))
  end

  test "a document: its title, its label, and each field it sends with its label and type" do
    lend("loan-1", "anna", "br-1", "North branch")

    assert {:ok, %{documents: [document], next: nil, format: format}} =
             documents("export_rig_loan_cards")

    assert is_binary(format)

    assert document == %{
             "key" => ["loan-1"],
             "title" => "loan-1",
             "label" => "Loan cards",
             "attributes" => [
               %{"field" => "loan_id", "label" => "Loan", "type" => "id", "value" => "loan-1"},
               %{
                 "field" => "status",
                 "label" => "Status",
                 "type" => "enum",
                 "value" => "On loan"
               },
               %{
                 "field" => "branch_id",
                 "label" => "Branch",
                 "type" => "id",
                 "value" => "North branch"
               },
               %{
                 "field" => "borrower_id",
                 "label" => "Borrower",
                 "type" => "id",
                 "value" => "anna"
               }
             ]
           }

    assert {:ok, %{documents: [branch]}} = documents("export_rig_branches")

    assert branch == %{
             "key" => ["br-1"],
             "title" => "North branch",
             "label" => "Branches",
             "attributes" => [
               %{"field" => "branch_id", "label" => "Branch", "type" => "id", "value" => "br-1"},
               %{
                 "field" => "name",
                 "label" => "Name",
                 "type" => "string",
                 "value" => "North branch"
               }
             ]
           }
  end

  test "a reference stays the id where no document the reader may read holds it" do
    lend("loan-1", "anna", "br-1", "North branch")
    lend("loan-2", "bart", "br-2", "South branch")
    lend("loan-3", "cleo")
    Repo.delete_all(from(b in "export_rig_branches", where: b.branch_id == "br-2"))

    assert {:ok, %{documents: cards}} = documents("export_rig_loan_cards")

    assert Enum.map(cards, &attribute(&1, "branch_id")["value"]) ==
             ["North branch", "br-2", nil]

    # A reader that may not read the branches sees no branch's title.
    assert {:ok, %{documents: cards}} =
             documents("export_rig_loan_cards", reader(["export_rig_loan_cards"]))

    assert Enum.map(cards, &attribute(&1, "branch_id")["value"]) == ["br-1", "br-2", nil]
  end

  # Its name would leave as a title although no contract lets the read model leave.
  test "a reference stays the id where the contract does not mark the read model that holds it" do
    lend("loan-1", "anna", "br-1", "North branch")
    input = %{"view" => "export_rig_loan_cards", "kind" => "documents"}
    unmarked = uncompiled(:branches, &Map.delete(&1, :ei))

    assert {:ok, %{documents: [card]}} = served(unmarked, input)
    assert attribute(card, "branch_id")["value"] == "br-1"
    assert {:ok, %{documents: [card]}} = served(Loans, input)
    assert attribute(card, "branch_id")["value"] == "North branch"
  end

  defmodule RefusesBranches do
    @moduledoc false
    @behaviour EhosContract.Authorizer

    @impl true
    def authorize(_actor, %{scope: {"view", "export_rig_branches"}}), do: {:error, :suspended}
    def authorize(actor, request), do: EhosContract.Authorizer.check(actor, request)
  end

  test "a reference stays the id where the host's Authorizer refuses the view that holds it" do
    lend("loan-1", "anna", "br-1", "North branch")
    previous = Application.get_env(:ehos_contract, :authorizer)
    Application.put_env(:ehos_contract, :authorizer, RefusesBranches)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ehos_contract, :authorizer, previous),
        else: Application.delete_env(:ehos_contract, :authorizer)
    end)

    assert {:ok, %{documents: [card]}} = documents("export_rig_loan_cards")
    assert attribute(card, "branch_id")["value"] == "br-1"
  end

  test "documents are read page by page, as rows are" do
    for i <- 1..5, do: lend("loan-#{i}", "b-#{i}", "br-1", "North branch")

    scan = fn scan, cursor, acc ->
      extra = if cursor, do: %{"limit" => "2", "cursor" => cursor}, else: %{"limit" => "2"}
      {:ok, page} = documents("export_rig_loan_cards", reader(), extra)
      acc = acc ++ Enum.map(page.documents, & &1["key"])
      if page.next, do: scan.(scan, page.next, acc), else: acc
    end

    assert scan.(scan, nil, []) == for(i <- 1..5, do: ["loan-#{i}"])
  end

  test "only a document view is read as documents, and every view as rows" do
    lend("loan-1", "anna", "br-1", "North branch")
    shelf = reader(["export_rig_shelf_list"])

    assert documents("export_rig_shelf_list", shelf) == {:error, :invalid_kind}

    assert {:ok, %{rows: [%{"values" => %{"status" => "lent", "branch_id" => "br-1"}}]}} =
             EhosContract.call(
               {:query, "ehos_export"},
               %{"view" => "export_rig_loan_cards"},
               actor: reader()
             )
  end

  test "documents with no view to take titles from are documents still" do
    Subscription.register!(Repo, [Implementations.consumer(@borrowers)])
    lend("loan-1", "anna", "br-1", "North branch")
    Testing.drain(only: @borrowers)

    assert {:ok, %{documents: [document]} = page} =
             documents("export_rig_borrowers", reader(["export_rig_borrowers"]))

    refute Map.has_key?(page, :rows)

    assert %{"key" => ["loan-1"], "title" => nil, "label" => "Borrowers"} = document
    assert Enum.map(document["attributes"], & &1["field"]) == ["loan_id", "borrower_id", "name"]
  end

  test "a page's reads share one time limit, each with what is left of it" do
    lend("loan-1", "anna", "br-1", "North branch")
    test = self()
    event = Repo.config()[:telemetry_prefix] ++ [:query]
    id = "page-limits-#{inspect(test)}"

    :telemetry.attach(
      id,
      event,
      fn _event, _measurements, %{params: params}, _config ->
        with ["statement_timeout", limit] <- params, do: send(test, {:limit, limit})
      end,
      nil
    )

    try do
      assert {:ok, %{documents: [_card]}} = documents("export_rig_loan_cards")
    after
      :telemetry.detach(id)
    end

    # The page's subscription row, its rows, the titles' subscription row and the titles.
    page = collect([])
    assert length(page) >= 4
    assert Enum.all?(page, &(String.to_integer(&1) in 1..10_000))
    assert page == Enum.sort_by(page, &String.to_integer/1, :desc)
  end

  defp collect(limits) do
    receive do
      {:limit, limit} -> collect(limits ++ [limit])
    after
      0 -> limits
    end
  end

  test "a page run in a caller's transaction sets the caller's limits back" do
    lend("loan-1", "anna", "br-1", "North branch")

    Repo.transaction(fn ->
      Repo.query!("SET LOCAL statement_timeout = 30000")
      Repo.query!("SET LOCAL lock_timeout = 7000")
      assert {:ok, %{documents: [_card]}} = documents("export_rig_loan_cards")

      assert %{rows: [["30s", "7s"]]} =
               Repo.query!(
                 "SELECT current_setting('statement_timeout'), current_setting('lock_timeout')"
               )
    end)
  end

  test "a page waits for no document view that only a row after it names" do
    lend("loan-1", "anna")
    lend("loan-2", "bob", "br-1", "North branch")
    Subscription.register!(Repo, [Implementations.consumer(@branches)])

    Repo.update_all(from(s in SubscriptionRecord, where: s.name == @branches),
      set: [status: "rebuilding"]
    )

    assert {:ok, %{documents: [%{"key" => ["loan-1"]}], next: next}} =
             documents("export_rig_loan_cards", reader(), %{"limit" => "1"})

    assert documents("export_rig_loan_cards", reader(), %{"limit" => "1", "cursor" => next}) ==
             {:error, {:not_ready, :rebuilding}}
  end

  test "a page that answers not_ready in a caller's transaction leaves that transaction whole" do
    lend("loan-1", "anna", "br-1", "North branch")
    Subscription.register!(Repo, [Implementations.consumer(@branches)])

    Repo.update_all(from(s in SubscriptionRecord, where: s.name == @branches),
      set: [status: "rebuilding"]
    )

    assert {:ok, :whole} =
             Repo.transaction(fn ->
               Repo.query!("SET LOCAL lock_timeout = 7000")
               assert documents("export_rig_loan_cards") == {:error, {:not_ready, :rebuilding}}
               assert %{rows: [["7s"]]} = Repo.query!("SELECT current_setting('lock_timeout')")
               :whole
             end)
  end

  describe "an application compiled without the compiler :ehos_contract" do
    test "does not export a read model that the compiler would refuse" do
      lend("loan-1", "anna")
      input = %{"view" => "export_rig_shelf_list"}
      actor = reader(["export_rig_shelf_list"])

      # The note, free text, is no longer blocked.
      unmarked = fn read_model ->
        fields =
          Enum.map(read_model.fields, &if(&1.name == :note, do: Map.put(&1, :ei, nil), else: &1))

        %{read_model | fields: fields}
      end

      assert served(uncompiled(:shelf_list, unmarked), input, actor) == {:error, :not_found}
      assert {:ok, %{rows: [_row]}} = served(Loans, input, actor)
    end

    test "shows no title that the compiler would refuse" do
      lend("loan-1", "anna")
      model = uncompiled(:loan_cards, &%{&1 | title: :borrower_id})
      input = %{"view" => "export_rig_loan_cards", "kind" => "documents"}

      assert {:ok, %{documents: [card]}} = served(model, input)
      assert card["title"] == nil
    end

    test "waits for no document view whose title it would not show" do
      lend("loan-1", "anna", "br-1", "North branch")
      Subscription.register!(Repo, [Implementations.consumer(@branches)])

      Repo.update_all(from(s in SubscriptionRecord, where: s.name == @branches),
        set: [status: "rebuilding"]
      )

      model = uncompiled(:branches, &%{&1 | title: :nowhere})
      input = %{"view" => "export_rig_loan_cards", "kind" => "documents"}

      assert {:ok, %{documents: [card]}} = served(model, input)
      assert attribute(card, "branch_id")["value"] == "br-1"
    end
  end

  test "a page of documents waits for a document view its references name" do
    lend("loan-1", "anna", "br-1", "North branch")
    Subscription.register!(Repo, [Implementations.consumer(@branches)])

    Repo.update_all(from(s in SubscriptionRecord, where: s.name == @branches),
      set: [status: "rebuilding"]
    )

    assert documents("export_rig_loan_cards") == {:error, {:not_ready, :rebuilding}}

    # A reader that may not read the branches does not wait for them.
    assert {:ok, %{documents: [_card]}} =
             documents("export_rig_loan_cards", reader(["export_rig_loan_cards"]))
  end
end
