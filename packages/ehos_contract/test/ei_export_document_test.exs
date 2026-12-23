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
              x-ehos-contract-text)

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

  # Every keyword of a field's schema is one EHOS's reader accepts, and every leaf says
  # its type.
  defp walk(schema) do
    assert Map.keys(schema) -- @allowed == []

    cond do
      Map.has_key?(schema, "properties") ->
        Enum.each(schema["properties"], fn {_, s} -> walk(s) end)

      Map.has_key?(schema, "items") ->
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

  test "a view that does not leave says why, with no fields and no format" do
    blocked = read_model(fields(), ei: :blocked)
    untabled = read_model(fields(), name: :member_counts, table: nil, key: [])

    assert [
             %{"exportable" => false, "because" => "no_table", "fields" => [], "name" => nil},
             %{"exportable" => false, "because" => "blocked", "fields" => [], "format" => nil}
           ] = build([blocked, untabled])["views"]

    assert build([blocked])["untyped_ids"] == []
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
    blocked = contract([read_model(fields(), ei: :blocked)])

    refute Document.leaves?(Document.build(domain, [blocked]))

    assert_raise ArgumentError, ~r/an invisible character: entity branch$/, fn ->
      Document.build(domain, [contract([read_model(fields())])])
    end
  end

  test "the document holds to its JSON Schema, a view that does not leave as well" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()

    blocked = read_model(fields(), name: :blocked_directory, table: "blocked", ei: :blocked)
    document = build([read_model(fields()), blocked]) |> Document.encode() |> Jason.decode!()

    case JSV.validate(document, schema) do
      {:ok, _valid} -> :ok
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

  # The bytes both tasks write, `mix ehos_contract.ei_export` and the bundle's `ei_export.json`.
  test "a document is a file of indented JSON with a line end, and leaves when one view does" do
    document =
      build([
        read_model(fields()),
        read_model(fields(), name: :a_list, table: "a_list", ei: :blocked)
      ])

    assert Document.file(document) == Document.encode(document, pretty: true) <> "\n"
    assert Jason.decode!(Document.file(document)) == Jason.decode!(Document.encode(document))
    assert Document.leaves?(document)

    refute Document.leaves?(build([read_model(fields(), ei: :blocked)]))
    refute Document.leaves?(build([read_model(fields(), table: nil, key: [])]))
    refute Document.leaves?(build([]))
  end
end
