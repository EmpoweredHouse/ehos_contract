defmodule EhosContract.EiExportFieldsTest do
  @moduledoc """
  What of a read model leaves for EHOS's reader, as the one resolver decides it (#808):
  each rule of precedence, the walk to a leaf's referent through aliases, lists and
  members, and how each leaf leaves. Over models written by hand, since the resolver
  reads only models.
  """

  use ExUnit.Case, async: true

  alias EhosContract.EiExport.Fields

  defp value(name, type, opts),
    do: Map.merge(%{name: name, type: type, fields: []}, Map.new(opts))

  defp member(name, type, opts \\ []),
    do:
      Map.merge(
        %{name: name, type: type, optional: false, personal: nil, subject: nil},
        Map.new(opts)
      )

  @domain %{
    values: [
      %{name: :note_text, type: :string, fields: []},
      %{name: :tax_number, type: :string, code: true, fields: []},
      %{name: :member_ref, type: :id, refers_to: :member, fields: []},
      %{name: :member_alias, type: :member_ref, fields: []},
      %{name: :member_refs, type: {:list, :member_ref}, fields: []},
      %{name: :loan_ref, type: :id, refers_to: :loan, fields: []},
      %{name: :plain_id, type: :id, fields: []},
      %{name: :secret, type: :string, ei: :blocked, fields: []},
      %{name: :secret_alias, type: :secret, fields: []},
      %{name: :money, type: :integer, unit: :cents, fields: []},
      %{name: :price, type: :money, fields: []}
    ],
    entities: [
      %{name: :member, subject: :member, fields: []},
      %{name: :branch, fields: []}
    ]
  }

  @contract %{
    id: "lending.membership",
    module: Lending.Membership,
    context: :membership,
    units: [%{name: :loan}],
    read_models: []
  }

  defp domain(values), do: %{@domain | values: @domain.values ++ values}

  defp view(fields, opts \\ [], values \\ []) do
    read_model =
      Map.merge(
        %{
          name: :member_directory,
          label: "Member directory",
          delivery: :in_transaction,
          table: "member_directory",
          key: [:membership_id],
          ei: :rows,
          fields: Enum.map(fields, fn {name, type, o} -> member(name, type, o) end)
        },
        Map.new(opts)
      )

    contract = %{@contract | read_models: [read_model]}
    Fields.view(contract, read_model, Fields.scope(domain(values), [contract]))
  end

  defp field(view, name), do: Enum.find(view.fields, &(&1.name == name))

  describe "a read model" do
    test "leaves when its contract marks it and it has a table" do
      fields = [{:membership_id, :id, []}]

      for mark <- [:rows, :document, :transcript] do
        assert %{exportable: true, because: nil, name: "member_directory"} =
                 view(fields, ei: mark)

        assert %{exportable: false, because: :no_table, name: nil} =
                 view(fields, ei: mark, table: nil)
      end
    end

    # A mark this release does not know is no mark: a model another release compiled.
    test "does not leave without a mark, whatever else it says" do
      for mark <- [nil, :blocked, :other], table <- ["member_directory", nil] do
        v = view([{:membership_id, :id, []}], ei: mark, table: table, title: :membership_id)
        assert %{exportable: false, because: :unmarked, document: false} = v
        assert %{exportable: false, because: :unmarked, title: nil} = Fields.served(v)
      end
    end

    test "says whether it is read as documents, and by which title and date" do
      assert %{document: true, title: :name, date: :joined_on} =
               view([{:name, :string, []}, {:joined_on, :date, []}],
                 ei: :document,
                 title: :name,
                 date: :joined_on
               )

      assert %{document: false, title: nil, date: nil} = view([{:name, :string, []}])
    end

    test "says whether its documents are speech, which one marked :transcript says" do
      fields = [{:name, :string, []}]
      assert %{document: true, medium: :transcript} = view(fields, ei: :transcript)
      assert %{document: true, medium: nil} = view(fields, ei: :document)
      assert %{document: false, medium: nil} = view(fields)
    end
  end

  describe "precedence" do
    test "1: a field marked blocked leaves nothing, whatever else it is" do
      v = view([{:member_id, :member_ref, ei: :blocked}, {:note, :string, ei: :blocked}])
      assert %{tree: nil, because: :blocked} = field(v, :member_id)
      assert %{tree: nil, because: :blocked} = field(v, :note)
    end

    test "2: a blocked value leaves nothing, through aliases and lists, even marked allowed" do
      v =
        view([
          {:a, :secret, []},
          {:b, :secret_alias, []},
          {:c, {:list, :secret}, []},
          {:d, :secret, ei: :allowed}
        ])

      for name <- [:a, :b, :c, :d], do: assert(%{tree: nil, because: :blocked} = field(v, name))
    end

    test "2: a member of a blocked value is pruned, and the rest of its value leaves" do
      card =
        value(:card, nil, fields: [member(:number, :secret), member(:holder, :member_ref)])

      v = view([{:card, :card, []}], [], [card])
      assert %{tree: %{kind: :composite, members: [%{name: :holder}]}} = field(v, :card)
    end

    test "3: a personal member is pruned, and nothing lifts it" do
      card =
        value(:card, nil,
          fields: [
            member(:holder, :member_ref, subject: :member),
            member(:email, :string, personal: :holder),
            member(:note, :note_text)
          ]
        )

      for marks <- [[], [ei: :allowed], [ei: :ehos_person]] do
        v = view([{:card, :card, marks}], [], [card])
        names = for m <- field(v, :card).tree.members, do: m.name
        assert names == [:holder, :note]
      end
    end

    test "4: allowed lifts personal, and lets an untyped id leave plain" do
      v =
        view([
          {:membership_id, :id, ei: :allowed},
          {:email, :string, personal: :member_id, ei: :allowed}
        ])

      assert %{personal: true, because: nil, tree: %{type: :string, pseudonym: nil}} =
               field(v, :email)

      assert %{type: :id, pseudonym: nil, listed: :untyped} = field(v, :membership_id).tree

      assert v.untyped_ids == [
               %{view: "member_directory", field: :membership_id, path: [], exit: "plain"}
             ]
    end

    test "4: allowed keeps the pseudonym of a subject's id, the field's or its referent's" do
      v =
        view([
          {:membership_id, :id, ei: :allowed},
          {:holder_id, :id, subject: :borrower, ei: :allowed},
          {:member_id, :member_ref, ei: :allowed},
          {:members, :member_refs, ei: :allowed}
        ])

      assert [{[], %{pseudonym: "borrower"}}] = Fields.leaves(field(v, :holder_id).tree)

      for name <- [:member_id, :members] do
        assert [{_path, %{pseudonym: "member", listed: nil}}] =
                 Fields.leaves(field(v, name).tree)
      end

      assert [%{field: :membership_id}] = v.untyped_ids
    end

    test "4: ehos_person sends every leaf as an EHOS person, personal or not, over a referent" do
      v =
        view([
          {:handled_by, :string, ei: :ehos_person},
          {:approver, :member_ref, ei: :ehos_person, personal: :x},
          {:reviewers, {:list, :id}, ei: :ehos_person}
        ])

      for name <- [:handled_by, :approver, :reviewers] do
        assert [{[], %{pseudonym: "ehos.person"}}] = Fields.leaves(field(v, name).tree)
      end

      assert v.untyped_ids == []
    end

    test "5: a personal field leaves nothing" do
      v = view([{:email, :string, personal: :member_id}])
      assert %{tree: nil, because: :personal} = field(v, :email)
    end

    test "6: a value whose members are all pruned is absent, and so is its field" do
      contact = value(:contact, nil, fields: [member(:email, :string, personal: :x)])
      v = view([{:contact, :contact, []}, {:contacts, {:list, :contact}, []}], [], [contact])
      assert %{tree: nil, because: :absent} = field(v, :contact)
      assert %{tree: nil, because: :absent} = field(v, :contacts)
    end
  end

  describe "a leaf's referent" do
    test "is the field's own, or the first a value along the aliases names, into lists" do
      v =
        view([
          {:own, :id, refers_to: :member},
          {:alias, :member_ref, []},
          {:alias_of_alias, :member_alias, []},
          {:list_of_alias, {:list, :member_ref}, []},
          {:alias_of_list, :member_refs, []},
          {:lists, {:list, {:list, {:id, :member}}}, []}
        ])

      for name <- [:own, :alias, :alias_of_alias, :list_of_alias, :alias_of_list, :lists] do
        assert [{[], %{type: :id, refers_to: :member, pseudonym: "member"}}] =
                 Fields.leaves(field(v, name).tree),
               "#{name}"
      end
    end

    test "a member starts from its own" do
      card = value(:card, nil, fields: [member(:holder, :member_ref), member(:loan, :loan_ref)])
      v = view([{:card, :card, refers_to: :branch}], [], [card])

      assert [{[:holder], %{refers_to: :member}}, {[:loan], %{refers_to: :loan}}] =
               Fields.leaves(field(v, :card).tree)
    end
  end

  describe "how a leaf leaves" do
    test "the subject its field says wins over its referent's" do
      v = view([{:member_id, :member_ref, subject: :borrower}])
      assert [{[], %{pseudonym: "borrower"}}] = Fields.leaves(field(v, :member_id).tree)
    end

    test "an id of a person's entity is a pseudonym of the entity's subject" do
      v = view([{:member_id, :member_ref, []}])

      assert [{[], %{pseudonym: "member", listed: nil}}] =
               Fields.leaves(field(v, :member_id).tree)
    end

    test "an id of a unit leaves plain, and is listed for the review" do
      v = view([{:loan_id, :loan_ref, []}])
      assert [{[], %{pseudonym: nil, listed: :unit}}] = Fields.leaves(field(v, :loan_id).tree)

      assert v.unit_ids == [
               %{view: "member_directory", field: :loan_id, path: [], refers_to: :loan}
             ]
    end

    test "an id of an entity that is no person's leaves plain, and is not listed" do
      v = view([{:branch_id, :id, refers_to: :branch}])
      assert [{[], %{pseudonym: nil, listed: nil}}] = Fields.leaves(field(v, :branch_id).tree)
      assert v.untyped_ids == [] and v.unit_ids == []
    end

    test "an id nobody typed is a pseudonym in the one domain of untyped ids, listed with its path" do
      card = value(:card, nil, fields: [member(:serial, :plain_id)])
      v = view([{:membership_id, :id, []}, {:card, :card, []}], [], [card])

      assert [{[], %{pseudonym: "untyped:id"}}] =
               Fields.leaves(field(v, :membership_id).tree)

      assert [{[:serial], %{pseudonym: "untyped:id"}}] =
               Fields.leaves(field(v, :card).tree)

      assert v.untyped_ids == [
               %{view: "member_directory", field: :membership_id, path: [], exit: "pseudonym"},
               %{view: "member_directory", field: :card, path: [:serial], exit: "pseudonym"}
             ]
    end

    test "anything else leaves plain, with the values and the unit on its way" do
      v = view([{:price, :price, []}, {:status, {:enum, [:open, :closed]}, []}])

      assert [{[], %{type: :integer, values: [:price, :money], unit: :cents, pseudonym: nil}}] =
               Fields.leaves(field(v, :price).tree)

      assert [{[], %{type: {:enum, [:open, :closed]}, pseudonym: nil}}] =
               Fields.leaves(field(v, :status).tree)
    end
  end

  describe "a field's label" do
    defp labelled(type, opts \\ []) do
      values = [
        value(:amount, :integer, label: "Amount", unit: :cents),
        value(:fee, :amount, []),
        value(:late_fee, :fee, label: "Late fee"),
        value(:fees, {:list, :fee}, []),
        value(:card, nil, label: "Card", fields: [member(:issued_on, :date, label: "Issued on")]),
        value(:address, nil, fields: [member(:street_code, :tax_number, label: "Street")]),
        value(:loop, {:list, :loop}, [])
      ]

      [field] = view([{:field, type, opts}], [], values).fields
      {field.label, field.shown}
    end

    test "is shown when it has one, whatever its value's" do
      assert labelled(:amount, label: "Owed") == {"Owed", "Owed"}
      assert labelled(:integer, label: "Owed") == {"Owed", "Owed"}
    end

    test "is its value's without one: the first in the chain that has one, through a list" do
      assert labelled(:amount) == {nil, "Amount"}
      assert labelled(:fee) == {nil, "Amount"}
      assert labelled(:late_fee) == {nil, "Late fee"}
      assert labelled({:list, :fee}) == {nil, "Amount"}
      assert labelled(:fees) == {nil, "Amount"}
      assert labelled(:card) == {nil, "Card"}
      assert labelled({:list, :card}) == {nil, "Card"}
    end

    test "is none where no value of its chain has one, a member's included" do
      for type <- [:integer, :price, :address, {:id, :branch}, {:enum, [:open]}, :loop],
          do: assert(labelled(type) == {nil, nil}, inspect(type))
    end
  end

  describe "a view as it is served" do
    test "is not exportable where the compiler's check would refuse a field of it" do
      # Free text nobody decided on, a key field that does not leave, a field marked
      # ei: :ehos_person that holds what is not an id or a string, a unit the export
      # document has no form for, and a subject its members do not take: a code in the card
      # would leave in clear although the whole says whose it is.
      for {fields, key} <- [
            {[{:membership_id, :id, []}, {:remark, :string, []}], [:membership_id]},
            {[{:membership_id, :id, ei: :blocked}], [:membership_id]},
            {[{:membership_id, :id, []}, {:visits, :integer, ei: :ehos_person}],
             [:membership_id]},
            {[{:membership_id, :id, []}, {:fee, :fee, []}], [:membership_id]},
            {[{:membership_id, :id, []}, {:card, :card, subject: :member}], [:membership_id]},
            {[{:membership_id, :id, []}, {:cards, {:list, :card_alias}, subject: :member}],
             [:membership_id]}
          ] do
        card = value(:card, nil, fields: [member(:number, :tax_number)])
        values = [value(:fee, :integer, unit: :PLN), card, value(:card_alias, :card, [])]
        v = view(fields, [key: key], values)
        assert v.exportable
        assert %{exportable: false, because: :refused} = Fields.served(v)
      end

      card = value(:card, nil, fields: [member(:number, :tax_number)])

      ok =
        view(
          [
            {:membership_id, :id, []},
            {:remark, :string, ei: :blocked},
            {:card, :card, []},
            {:kept, :card, subject: :member, ei: :blocked},
            {:holders, {:list, :plain_id}, subject: :member}
          ],
          [],
          [card]
        )

      assert Fields.served(ok) == ok
    end

    test "shows no title the compiler's check would refuse, and keeps one it would not" do
      fields = [
        {:membership_id, :id, []},
        {:holder, :member_ref, subject: :member},
        {:name, :string, personal: :holder, ei: :allowed, label: "Name"},
        {:card_name, :string, ei: :allowed}
      ]

      for title <- [:name, :holder, :nowhere] do
        v = view(fields, ei: :document, title: title)
        assert %{exportable: true, title: nil} = Fields.served(v)
      end

      v = view(fields, ei: :document, title: :card_name)
      assert Fields.served(v) == v
    end

    test "uses no date the compiler's check would refuse, and keeps one it would not" do
      card = value(:card, nil, fields: [member(:issued_on, :date)])
      day = value(:day, :date, [])

      fields = [
        {:membership_id, :id, []},
        {:holder, :member_ref, subject: :member},
        {:born_on, :date, personal: :holder},
        {:met_on, :date, personal: :holder, ei: :allowed},
        {:left_on, :date, ei: :blocked},
        {:seen_on, :date, subject: :member},
        {:visits, {:list, :date}, []},
        {:card, :card, []},
        {:joined_on, :day, optional: true},
        {:renewed_at, :timestamp, []}
      ]

      for {date, problem} <- [
            nowhere: :missing,
            born_on: :withheld,
            left_on: :withheld,
            visits: :not_one_value,
            card: :not_one_value,
            membership_id: :not_a_date,
            seen_on: :pseudonym
          ] do
        v = view(fields, [ei: :document, date: date], [card, day])
        assert Fields.date_problem(v) == problem
        assert %{exportable: true, date: nil} = Fields.served(v)
      end

      # Through an alias, optional, and of someone's personal data that leaves.
      for date <- [:joined_on, :renewed_at, :met_on] do
        v = view(fields, [ei: :document, date: date], [card, day])
        assert Fields.date_problem(v) == nil
        assert Fields.served(v) == v
      end
    end

    test "names a title, a date and a medium only where it is served as documents" do
      fields = [
        {:membership_id, :id, []},
        {:name, :string, ei: :allowed},
        {:joined_on, :date, []},
        {:remark, :string, ei: :blocked}
      ]

      named = [title: :name, date: :joined_on]

      assert %{title: :name, date: :joined_on} =
               Fields.served(view(fields, [ei: :document] ++ named))

      speech = view(fields, [ei: :transcript] ++ named)
      assert %{title: :name, date: :joined_on, medium: :transcript} = Fields.served(speech)
      undecided = List.replace_at(fields, 3, {:remark, :string, []})

      for v <- [
            view(fields, named),
            view(fields, [ei: nil] ++ named),
            view(fields, [ei: :transcript, table: nil] ++ named),
            view(undecided, [ei: :transcript] ++ named)
          ],
          do: assert(%{title: nil, date: nil, medium: nil} = Fields.served(v))

      other = %{@contract | id: "club.other", read_models: [%{name: :other, table: speech.name}]}
      own = %{@contract | read_models: [%{name: :member_directory, table: speech.name}]}
      assert %{because: :refused, medium: nil} = Fields.served(speech, [own, other])
    end

    test "is not exportable when another read model keeps its rows in the same table" do
      read_model = fn name, table ->
        %{
          name: name,
          label: "Member directory",
          delivery: :in_transaction,
          table: table,
          key: [:membership_id],
          ei: :rows,
          fields: [member(:membership_id, :id)]
        }
      end

      one = %{@contract | read_models: [read_model.(:member_directory, "member_directory")]}

      other = %{
        @contract
        | id: "club.other",
          read_models: [read_model.(:directory, "Member_Directory")]
      }

      assert [%{exportable: true}] = Fields.views(domain([]), [one])

      assert [%{exportable: false, because: :refused}, %{exportable: false, because: :refused}] =
               Fields.views(domain([]), [one, other])

      # The other's rows are in the table whether or not it leaves.
      unmarked = update_in(other.read_models, fn [r] -> [Map.delete(r, :ei)] end)
      assert [%{exportable: false, because: :refused}] = Fields.views(domain([]), [one, unmarked])
    end

    test "is one of a domain's only where a contract marks its read model" do
      read_model =
        &%{name: &1, label: "Any", delivery: :in_transaction, table: &2, key: [], fields: []}

      contract = %{
        @contract
        | read_models: [
            read_model.(:unmarked, "unmarked"),
            Map.put(read_model.(:untabled, nil), :ei, :rows),
            Map.put(read_model.(:marked, "marked"), :ei, :rows)
          ]
      }

      assert [
               %{read_model: :marked, exportable: true},
               %{read_model: :untabled, exportable: false, because: :no_table}
             ] = Fields.views(domain([]), [contract])
    end

    test "is what every view of a domain is" do
      read_model = %{
        name: :member_directory,
        label: "Member directory",
        delivery: :in_transaction,
        table: "member_directory",
        key: [:membership_id],
        ei: :rows,
        fields: [member(:membership_id, :id), member(:remark, :string)]
      }

      contract = %{@contract | read_models: [read_model]}
      assert [%{exportable: false, because: :refused}] = Fields.views(domain([]), [contract])
    end
  end

  describe "text" do
    test "is a string leaf, not a code, not sent as a pseudonym" do
      v =
        view([
          {:note, :note_text, []},
          {:tax, :tax_number, []},
          {:handled_by, :string, ei: :ehos_person}
        ])

      text = fn name -> v |> field(name) |> Map.fetch!(:tree) |> Fields.text?() end
      assert text.(:note)
      refute text.(:tax)
      refute text.(:handled_by)
    end
  end
end
