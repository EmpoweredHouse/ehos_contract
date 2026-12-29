defmodule EhosContract.EiExportDocumentTest do
  @moduledoc """
  The export document, `ehos.ei_export/v1` (#808): built from the sandbox-free
  `UniversalityGate` and from models written here, checked against its JSON Schema and
  against what EHOS's reader checks beyond it.
  """

  use ExUnit.Case, async: true

  alias EhosContract.EiExport.{Document, Fields}

  @allowed ~w(type enum const format pattern minLength maxLength minimum maximum items
              properties required additionalProperties x-ehos-contract-type
              x-ehos-contract-refers-to x-ehos-pseudonym x-ehos-contract-enum-labels
              x-ehos-contract-text x-ehos-contract-unit)

  defp member(name, type, opts \\ []),
    do:
      Map.merge(
        %{name: name, type: type, optional: false, personal: nil, subject: nil, label: nil},
        Map.new(opts)
      )

  @domain %{
    format: 1,
    kind: :domain,
    module: Lending.Domain,
    name: :lending,
    values: [
      %{name: :member_ref, type: :id, refers_to: :member, fields: []},
      %{name: :loan_ref, type: :id, refers_to: :loan, fields: []},
      %{name: :note_text, type: :string, fields: []},
      %{name: :money, type: :integer, unit: :cents, fields: []},
      %{name: :fee, type: :money, fields: []},
      %{
        name: :card,
        type: nil,
        fields: [
          %{name: :holder, type: :member_ref, optional: false, personal: nil, subject: nil},
          %{name: :email, type: :string, optional: false, personal: :holder, subject: nil},
          %{name: :issued_on, type: :date, optional: true, personal: nil, subject: nil}
        ]
      }
    ],
    entities: [
      %{name: :member, label: "Member", subject: :member, fields: []},
      %{name: :branch, label: "Branch", fields: []}
    ]
  }

  defp contract(read_models) do
    %{
      format: 1,
      kind: :contract,
      id: "lending.membership",
      module: Lending.Membership,
      domain: Lending.Domain,
      context: :membership,
      units: [%{name: :loan}],
      read_models: read_models
    }
  end

  defp read_model(fields, opts \\ []) do
    Map.merge(
      %{
        name: :member_directory,
        label: "Member directory",
        delivery: :in_transaction,
        table: "member_directory",
        key: [:membership_id],
        ei: :rows,
        fields: fields
      },
      Map.new(opts)
    )
  end

  defp fields do
    [
      member(:membership_id, :id, label: "Membership"),
      member(:member_id, :member_ref, label: "Member"),
      member(:loan_id, :loan_ref),
      member(:status, {:enum, [{:open, "Open"}, {:closed, "Closed"}]}),
      member(:note, :note_text, ei: :allowed),
      member(:email, :string, personal: :member_id),
      member(:card, :card, optional: true),
      member(:handled_by, :string, ei: :ehos_person)
    ]
  end

  defp build(read_models), do: Document.build(@domain, [contract(read_models)])

  # Every keyword of a field's schema is one EHOS's reader accepts, every leaf says its
  # type, and only a leaf says a unit.
  defp walk(schema) do
    assert Map.keys(schema) -- @allowed == []

    cond do
      Map.has_key?(schema, "properties") ->
        refute Map.has_key?(schema, "x-ehos-contract-unit")
        Enum.each(schema["properties"], fn {_, s} -> walk(s) end)

      Map.has_key?(schema, "items") ->
        refute Map.has_key?(schema, "x-ehos-contract-unit")
        walk(schema["items"])

      true ->
        assert Map.has_key?(schema, "x-ehos-contract-type")
    end
  end

  defp leaves(schema) do
    cond do
      Map.has_key?(schema, "properties") ->
        Enum.flat_map(schema["properties"], fn {_, s} -> leaves(s) end)

      Map.has_key?(schema, "items") ->
        leaves(schema["items"])

      true ->
        [schema]
    end
  end

  test "a view says what leaves, and how" do
    document = build([read_model(fields())])

    assert %{
             "schema" => "ehos.ei_export/v1",
             "application" => "lending",
             "entities" => [
               %{"name" => "branch", "person" => false, "subject" => nil},
               %{"name" => "member", "person" => true, "subject" => "member"}
             ],
             "views" => [view]
           } = document

    assert %{
             "name" => "member_directory",
             "contract" => "lending.membership",
             "read_model" => "member_directory",
             "context" => "membership",
             "exportable" => true,
             "because" => nil,
             "key" => ["membership_id"]
           } = view

    assert view["format"] =~ ~r/^[0-9a-f]{12}$/

    names = for f <- view["fields"], do: f["name"]
    # The personal field stays; the card leaves without its personal member.
    assert names == ~w(membership_id member_id loan_id status note card handled_by)

    exits = Map.new(view["fields"], &{&1["name"], &1["exit"]})

    assert exits == %{
             "membership_id" => "pseudonym",
             "member_id" => "pseudonym",
             "loan_id" => "plain",
             "status" => "plain",
             "note" => "plain",
             "card" => "pseudonym",
             "handled_by" => "pseudonym"
           }

    schema = Map.new(view["fields"], &{&1["name"], &1["schema"]})
    assert schema["member_id"]["x-ehos-pseudonym"] == "member"
    assert schema["member_id"]["x-ehos-contract-refers-to"] == "member"
    assert schema["handled_by"]["x-ehos-pseudonym"] == "ehos.person"
    assert schema["membership_id"]["x-ehos-pseudonym"] == "untyped:id"
    assert schema["loan_id"]["x-ehos-contract-refers-to"] == "loan"
    refute Map.has_key?(schema["loan_id"], "x-ehos-pseudonym")

    assert schema["status"]["x-ehos-contract-enum-labels"] == %{
             "open" => "Open",
             "closed" => "Closed"
           }

    assert %{
             "type" => ["object", "null"],
             "required" => ["holder"],
             "properties" => %{"holder" => _, "issued_on" => %{"type" => ["string", "null"]}}
           } = schema["card"]

    refute Map.has_key?(schema["card"]["properties"], "email")

    assert document["untyped_ids"] == [
             %{
               "view" => "member_directory",
               "field" => "membership_id",
               "path" => [],
               "exit" => "pseudonym"
             }
           ]

    assert document["unit_ids"] == [
             %{
               "view" => "member_directory",
               "field" => "loan_id",
               "path" => [],
               "refers_to" => "loan"
             }
           ]
  end

  test "a field's schema keeps to what EHOS's reader accepts, and its markers to its exit" do
    for view <- build([read_model(fields())])["views"], field <- view["fields"] do
      walk(field["schema"])
      marked = Enum.any?(leaves(field["schema"]), &Map.has_key?(&1, "x-ehos-pseudonym"))
      assert marked == (field["exit"] == "pseudonym"), field["name"]

      for leaf <- leaves(field["schema"]), Map.has_key?(leaf, "x-ehos-pseudonym") do
        assert leaf["type"] in ["string", "integer", ["string", "null"], ["integer", "null"]]
      end
    end
  end

  test "a leaf says the unit its value counts in, through an alias, a list and a member" do
    bill = %{
      name: :bill,
      type: nil,
      fields: [member(:total, :money), member(:issued_on, :date)]
    }

    domain = %{@domain | values: @domain.values ++ [bill]}

    fields = [
      member(:membership_id, :id, label: "Membership"),
      member(:owed, :money, optional: true),
      member(:fee, :fee),
      member(:fines, {:list, :money}),
      member(:last_bill, :bill),
      member(:visits, :integer)
    ]

    document = Document.build(domain, [contract([read_model(fields)])])
    schema = Map.new(hd(document["views"])["fields"], &{&1["name"], &1["schema"]})

    assert %{"x-ehos-contract-unit" => "cents", "type" => ["integer", "null"]} = schema["owed"]
    assert schema["fee"]["x-ehos-contract-unit"] == "cents"
    assert schema["fines"]["items"]["x-ehos-contract-unit"] == "cents"

    assert schema["last_bill"]["properties"]["total"]["x-ehos-contract-unit"] == "cents"

    for leaf <- [
          schema["visits"],
          schema["membership_id"],
          schema["last_bill"]["properties"]["issued_on"]
        ],
        do: refute(Map.has_key?(leaf, "x-ehos-contract-unit"))

    for {_name, s} <- schema, do: walk(s)
    valid!(document)
  end

  test "a field without a label has its value's, which moves no format" do
    build = fn money ->
      values =
        Enum.map(@domain.values, &if(&1.name == :money, do: Map.merge(&1, money), else: &1))

      fields = [
        member(:membership_id, :id),
        member(:owed, :money, label: "Owed today"),
        member(:fee, :fee),
        member(:fines, {:list, :money})
      ]

      Document.build(%{@domain | values: values}, [contract([read_model(fields)])])
    end

    labels = fn document ->
      Map.new(hd(document["views"])["fields"], &{&1["name"], &1["label"]})
    end

    labelled = build.(%{label: "Amount, in cents"})
    unlabelled = build.(%{})

    assert labels.(labelled) == %{
             "membership_id" => nil,
             "owed" => "Owed today",
             "fee" => "Amount, in cents",
             "fines" => "Amount, in cents"
           }

    assert labels.(unlabelled) == %{
             "membership_id" => nil,
             "owed" => "Owed today",
             "fee" => nil,
             "fines" => nil
           }

    assert hd(labelled["views"])["format"] == hd(unlabelled["views"])["format"]
    valid!(labelled)

    assert_raise ArgumentError,
                 ~r/character: field fee of member_directory \(its own label, or its value's\)/,
                 fn ->
                   build.(%{label: "Amo\u200Bunt"})
                 end
  end

  test "a view read as documents says the field that dates each one" do
    fields = fields() ++ [member(:joined_on, :date, label: "Joined on")]
    build = &hd(build([read_model(fields, &1)])["views"])

    dated = build.(ei: :document, date: :joined_on)
    undated = build.(ei: :document)

    assert %{"document" => true, "title" => nil, "date" => "joined_on"} = dated
    assert undated["date"] == nil
    refute dated["format"] == undated["format"]

    # What the compiler refuses is not in the document: a date of rows, one that is not a
    # date, and one of a view that does not leave.
    assert %{"document" => false, "date" => nil} = build.(date: :joined_on)
    assert build.(ei: :document, date: :status)["date"] == nil

    assert %{"exportable" => false, "date" => nil} =
             build.(ei: :document, table: nil, date: :joined_on)

    valid!(build([read_model(fields, ei: :document, date: :joined_on)]))
  end

  test "a view says that its documents are speech, which moves nothing else, its format included" do
    build = &hd(build([read_model(fields(), &1)])["views"])

    written = build.(ei: :document, title: :note)
    speech = build.(ei: :transcript, title: :note)

    assert %{"document" => true, "medium" => nil} = written
    assert speech == %{written | "medium" => "transcript"}

    assert %{"document" => false, "medium" => nil} = build.([])

    assert %{"document" => true, "exportable" => false, "medium" => nil} =
             build.(ei: :transcript, table: nil)

    document = valid!(build([read_model(fields(), ei: :transcript)]))

    for wrong <- [
          update_in(document, ["views", Access.at(0)], &Map.delete(&1, "medium")),
          put_in(document, ["views", Access.at(0), "medium"], "document"),
          put_in(document, ["views", Access.at(0), "medium"], true)
        ],
        do: assert({:error, _} = JSV.validate(wrong, schema()))
  end

  test "a field says whether it is personal and leaves because it says so" do
    fields = [
      member(:membership_id, :id, label: "Membership"),
      member(:holder, :member_ref),
      member(:name, :string, personal: :holder, ei: :allowed),
      member(:login, :string, personal: :holder, ei: :ehos_person),
      member(:email, :string, personal: :holder),
      member(:note, :note_text, ei: :allowed)
    ]

    allowed =
      Map.new(hd(build([read_model(fields)])["views"])["fields"], fn field ->
        {field["name"], field["personal_allowed"]}
      end)

    assert allowed == %{
             "membership_id" => false,
             "holder" => false,
             "name" => true,
             "login" => true,
             "note" => false
           }
  end

  test "a read model that no contract marks is not in the document, its name included" do
    unmarked = read_model(fields(), name: :club_secrets, table: "club_secrets", ei: nil)

    assert %{"views" => [], "untyped_ids" => [], "unit_ids" => []} = none = build([unmarked])
    valid!(none)

    assert build([read_model(fields()), unmarked]) == build([read_model(fields())])
  end

  test "says in one sentence what it lets out" do
    unmarked = read_model(fields(), ei: nil)
    untabled = read_model(fields(), name: :member_counts, table: nil, key: [])

    assert Document.summary(build([unmarked])) ==
             "the contracts mark no read model with ei:, so nothing leaves for EHOS's reader"

    assert Document.summary(build([read_model(fields()), untabled])) ==
             "EHOS's reader may read 1 of the 2 read models that the contracts mark with ei:"
  end

  test "a marked view that does not leave says why, with no fields and no format" do
    refused = read_model([member(:membership_id, :id), member(:remark, :string)])
    untabled = read_model(fields(), name: :member_counts, table: nil, key: [])

    assert [
             %{"exportable" => false, "because" => "no_table", "fields" => [], "name" => nil},
             %{"exportable" => false, "because" => "refused", "fields" => [], "format" => nil}
           ] = build([refused, untabled])["views"]

    assert build([refused])["untyped_ids"] == []
  end

  test "a label moves no format; a type, a referent, a mark, nullability or personal data does" do
    base = Document.build(@domain, [contract([read_model(fields())])])
    format = fn document -> hd(document["views"])["format"] end

    relabelled =
      fields()
      |> Enum.map(&%{&1 | label: "Another"})
      |> read_model(label: "Another")
      |> List.wrap()

    assert format.(build(relabelled)) == format.(base)

    changed = [
      List.replace_at(fields(), 3, member(:status, {:enum, [:open, :closed, :frozen]})),
      List.replace_at(fields(), 2, member(:loan_id, :member_ref)),
      List.replace_at(fields(), 4, member(:note, :note_text, ei: :blocked)),
      List.replace_at(fields(), 2, member(:loan_id, :loan_ref, optional: true))
    ]

    for fields <- changed, do: refute(format.(build([read_model(fields)])) == format.(base))

    # Two values of one type and name in two units: only the unit tells them apart.
    counted = fn unit ->
      money = %{name: :money, type: :integer, unit: unit, fields: []}
      values = Enum.reject(@domain.values, &(&1.name == :money)) ++ [money]
      fields = fields() ++ [member(:owed, :money)]
      Document.build(%{@domain | values: values}, [contract([read_model(fields)])])
    end

    refute format.(counted.(:cents)) == format.(counted.(:pence))

    # An optional field that leaves and becomes personal: nullable before and after, so
    # only the field's being personal tells an approval apart.
    note = &List.replace_at(fields(), 4, member(:note, :note_text, [ei: :allowed] ++ &1))
    optional = build([read_model(note.(optional: true))])
    personal = build([read_model(note.(optional: true, personal: :member_id))])
    refute format.(personal) == format.(optional)
  end

  test "a label with a control or invisible character is refused" do
    for word <- ["Mem\u0000ber", "Mem\u200Bber", "Member\u2028"] do
      assert_raise ArgumentError, ~r/control or an invisible character: field member_id/, fn ->
        build([
          read_model(List.replace_at(fields(), 1, member(:member_id, :member_ref, label: word)))
        ])
      end
    end
  end

  test "a label with an invisible character is refused only where a read model leaves" do
    domain = put_in(@domain, [:entities, Access.at(1), :label], "Bran\u200Bch")
    unmarked = contract([read_model(fields(), ei: nil)])

    refute Document.leaves?(Document.build(domain, [unmarked]))

    assert_raise ArgumentError, ~r/an invisible character: entity branch$/, fn ->
      Document.build(domain, [contract([read_model(fields())])])
    end
  end

  test "the document holds to its JSON Schema, a view that does not leave as well" do
    untabled = read_model(fields(), name: :counts, table: nil, key: [])
    document = valid!(build([read_model(fields()), untabled]))

    # A view says its date, and a unit is a name.
    [_, view] = document["views"]
    undated = put_in(document, ["views", Access.at(1)], Map.delete(view, "date"))

    counted =
      put_in(
        document,
        ["views", Access.at(1), "fields", Access.at(0), "schema", "x-ehos-contract-unit"],
        "PLN"
      )

    # A view says why it stays in the two words there are: a blocked one is not in it.
    blocked = put_in(document, ["views", Access.at(0), "because"], "blocked")

    for wrong <- [undated, counted, blocked],
        do: assert({:error, _} = JSV.validate(wrong, schema()))
  end

  defp schema, do: Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()

  # The document as a reader has it, held to its JSON Schema.
  defp valid!(document) do
    document = document |> Document.encode() |> Jason.decode!()

    case JSV.validate(document, schema()) do
      {:ok, _valid} -> document
      {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
    end
  end

  # The review marks free text, since a name in it leaves as it is. A leaf says it is text
  # exactly where the compiler would refuse its field without `ei: :allowed`: a code of the
  # domain, an id, an EHOS person's `sub` and an enum are not.
  test "a leaf of free text says so, where the compiler refuses a field without ei: :allowed" do
    domain =
      Map.update!(
        @domain,
        :values,
        &[%{name: :shelf_code, type: :string, code: true, fields: []} | &1]
      )

    fields = [
      member(:membership_id, :id, label: "Membership"),
      member(:member_id, :member_ref, label: "Member"),
      member(:shelf, :shelf_code),
      member(:status, {:enum, [{:open, "Open"}, {:closed, "Closed"}]}),
      member(:note, :note_text, ei: :allowed),
      member(:notes, {:list, :note_text}, ei: :allowed),
      member(:email, :string, personal: :member_id, ei: :allowed),
      member(:card, :card, optional: true, ei: :allowed),
      member(:handled_by, :string, ei: :ehos_person)
    ]

    contracts = [contract([read_model(fields)])]
    [%{"fields" => exported}] = Document.build(domain, contracts)["views"]
    [view] = Fields.views(domain, contracts)

    marked =
      for field <- exported,
          path <- texts(field["schema"], []),
          do: [String.to_atom(field["name"]) | path]

    refused =
      for field <- view.fields,
          field.tree != nil,
          {:free_text, paths} <- Fields.problems(view, %{field | mark: nil}),
          path <- paths,
          do: [field.name | path]

    assert Enum.sort(marked) == Enum.sort(refused)
    assert Enum.sort(marked) == [[:email], [:note], [:notes]]

    # The mark moves no format: a row has the same bytes whether its string is a code or text.
    code = fn %{name: name} = value ->
      if name == :note_text, do: Map.put(value, :code, true), else: value
    end

    [coded] =
      Document.build(Map.update!(domain, :values, &Enum.map(&1, code)), contracts)["views"]

    [plain] = Document.build(domain, contracts)["views"]

    assert coded["format"] == plain["format"]

    assert for(field <- coded["fields"], _path <- texts(field["schema"], []), do: field["name"]) ==
             ["email"]
  end

  test "the schema takes a leaf marked as text, and only with true" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    document = build([read_model(fields())]) |> Document.encode() |> Jason.decode!()
    note = ["views", Access.at(0), "fields", Access.filter(&(&1["name"] == "note")), "schema"]

    assert [%{"x-ehos-contract-text" => true}] = get_in(document, note)
    assert {:ok, _valid} = JSV.validate(document, schema)

    for wrong <- [false, "true", 1] do
      document = put_in(document, note ++ ["x-ehos-contract-text"], wrong)
      assert {:error, _} = JSV.validate(document, schema), inspect(wrong)
    end
  end

  # The paths under a field's schema of each leaf marked as text; a list adds no name.
  defp texts(%{"properties" => properties}, path),
    do: Enum.flat_map(properties, fn {name, s} -> texts(s, path ++ [String.to_atom(name)]) end)

  defp texts(%{"items" => items}, path), do: texts(items, path)

  defp texts(leaf, path) do
    case Map.fetch(leaf, "x-ehos-contract-text") do
      {:ok, true} -> [path]
      {:ok, other} -> flunk("x-ehos-contract-text is #{inspect(other)} at #{inspect(path)}")
      :error -> []
    end
  end

  # A domain's name may hold "-", as `:"my-shop"`: it is the application's name and the
  # first segment of every contract's id. The schema admits what the engine's rule admits,
  # and refuses what it refuses, a final line break included.
  test "a domain whose name holds a hyphen writes a document that holds to the schema" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()

    document =
      %{@domain | name: :"my-shop"}
      |> Document.build([%{contract([read_model(fields())]) | id: "my-shop.membership"}])
      |> Document.encode()
      |> Jason.decode!()

    assert document["application"] == "my-shop"
    assert [%{"contract" => "my-shop.membership"}] = document["views"]

    case JSV.validate(document, schema) do
      {:ok, _valid} -> :ok
      {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
    end

    contract = fn id -> put_in(document, ["views", Access.at(0), "contract"], id) end

    refused =
      Enum.map(
        ["-shop", "my-shop-", "My-shop", "my.shop", "my-shop\n"],
        &%{document | "application" => &1}
      ) ++
        Enum.map(["my-shop.mem-bership", "my-shop-.membership", "my-shop.membership\n"], contract)

    for wrong <- refused, do: assert({:error, _} = JSV.validate(wrong, schema), inspect(wrong))
  end

  test "the same declarations give the same bytes, whatever order the contracts come in" do
    other = %{
      contract([read_model(fields(), name: :a_list)])
      | id: "lending.a",
        module: Lending.A
    }

    one = Document.build(@domain, [contract([read_model(fields())]), other])
    two = Document.build(@domain, [other, contract([read_model(fields())])])

    assert Document.encode(one) == Document.encode(two)
    assert Enum.map(one["views"], & &1["contract"]) == ["lending.a", "lending.membership"]
  end

  test "a document leaves when one read model does" do
    assert Document.leaves?(
             build([
               read_model(fields()),
               read_model(fields(), name: :a_list, table: nil, key: [])
             ])
           )

    refute Document.leaves?(build([read_model(fields(), ei: nil)]))
    refute Document.leaves?(build([read_model(fields(), table: nil, key: [])]))
    refute Document.leaves?(build([]))
  end
end
