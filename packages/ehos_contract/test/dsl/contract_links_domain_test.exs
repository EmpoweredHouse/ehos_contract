defmodule EhosContract.ContractLinksDomainTest do
  @moduledoc """
  v2 plan, E5b: **the L3 rules that read the domain** — X1–X4, and the parts of D10,
  D11 and (from E8) F7 a contract cannot check alone (v2 §6, §16). Each violation names the
  declaration's file and line, and has a control beside it that passes.
  """

  use EhosContract.DslCase, async: false

  @domain EhosContract.Fixtures.LinksClinic

  # The same domain under an EHOS application's name, which may hold a dash (#50).
  @dashed EhosContract.Fixtures.LinksDashedShop

  setup_all do
    for {module, name, file} <- [
          {@domain, :clinic, "links_clinic.ex"},
          {@dashed, :"my-shop", "links_dashed_shop.ex"}
        ] do
      compile(domain_source(module, name), file)
    end

    :ok
  end

  defp domain_source(module, name) do
    """
    defmodule #{inspect(module)} do
      use EhosContract.Domain, name: #{inspect(name)}, language: :en

      context :settlement, "Settlement", subdomain: :core
      context :scheduling, "Schedule", subdomain: :supporting

      actor :reception, :human, "Reception", scope: [:clinic_id]
      actor :cashier, :human, "Cashier"
      actor :scheduler, :human, "Front desk", context: :scheduling

      subject :patient, "Patient"
      value :money, :integer, unit: :cents
      value :deposit, :integer, unit: :PLN
      value :settled_on, :date
      value :fee, :money, label: "Fee"

      value :contact do
        field :patient_id, :id, subject: :patient
        field :phone, :string, personal: :patient_id
      end

      value :contact_ref, :contact
      value :clinic_ids, {:list, :id}
      value :period_id, :id
      value :clinic_ref, {:id, :clinic}

      value :visit_need do
        field :clinic_ids, {:list, :id}
      end

      value :referral do
        field :contact, :contact_ref
      end

      value :visit_note do
        field :author_id, :id
        field :text, :string
      end
      external :payer_registry, "Payer registry", direction: :outbound

      entity :clinic, "Clinic", context: :settlement, identity: :clinic_id do
        field :city, :string
      end

      subdomain :core, "Core", type: :core
      subdomain :supporting, "Supporting", type: :supporting
    end
    """
  end

  # Line 4 of the file is the first line of the body.
  defp source(name, body, opts) do
    domain = Keyword.get(opts, :domain, inspect(@domain))
    context = Keyword.get(opts, :context, :settlement)
    namespace = Keyword.get(opts, :namespace, "clinic")

    """
    defmodule EhosContract.Fixtures.#{name} do
      use EhosContract.Contract, domain: #{domain}, context: #{inspect(context)}, id: "#{namespace}.#{contract_name(name)}"

    #{body}
    end
    """
  end

  defp links(name, body, opts \\ []),
    do: links([{"#{Macro.underscore(name)}.ex", source(name, body, opts)}])

  # Everything the rules below read, named right.
  @body """
    aggregate :visit, "Visit" do
      identity :visit_id

      invariant :paid_once, "A visit is paid once"

      command :record_payment, "Payment",
        by: [:reception, :cashier], emits: :payment_recorded, rejects: :paid_once do
        field :amount, :money
        field :patient_id, :id, subject: :patient
      end

      event :payment_recorded, "Paid", depends_on: :payer_registry do
        field :amount, :money
        field :clinic_id, {:id, :clinic}
        field :amounts, {:list, :money}
        field :patient_id, :id, subject: :patient
      end
    end

    process_manager :visit_chase, "Chase" do
      correlate :visit_id
      starts_on :payment_recorded
    end

    effect :notify_payer, "Notify the payer", handles: :payment_recorded,
      calls: :payer_registry, idempotency: [key: :visit_id, owner: :self]

    read_model :payments, "Payments", projects: :payment_recorded do
      field :clinic_id, :id
      field :amount, :money
    end

    query :payments_in_clinic, "Payments in a clinic",
      reads: :payments, by: :reception do
      param :clinic_id, :id
      scope :clinic_id
    end

    publish :payment_recorded,
      from: :payment_recorded, fields: [:visit_id, :amount]

    scenario "a payment accepted" do
      command :record_payment, %{amount: 100, patient_id: "p-1"}
      expect :payment_recorded
    end

    scenario "a second payment refused" do
      command :record_payment, %{amount: 100, patient_id: "p-1"}
      actor :cashier
      rejected :paid_once
    end
  """

  test "control: a contract naming its domain right passes every rule" do
    assert links("LinksRight", @body) == []
  end

  describe "X1: the domain and the context" do
    test "domain: naming a module that is not a compiled domain points at the use line" do
      violations = links("LinksNoDomain", @body, domain: "EhosContract.Fixtures.Nowhere")

      assert assert_linked(violations, "X1:", "links_no_domain.ex", 2) =~
               "names domain EhosContract.Fixtures.Nowhere, which is not a compiled " <>
                 "EhosContract.Domain"

      # With no domain there is nothing to check the rest against.
      assert length(violations) == 1
    end

    test "a context the domain does not declare" do
      violations = links("LinksNoContext", @body, context: :setlement)

      assert assert_linked(violations, "X1:", "links_no_context.ex", 2) =~
               "belongs to context :setlement, which #{inspect(@domain)} does not declare; " <>
                 "did you mean :settlement?"
    end
  end

  describe "X2: every actor named is the domain's, and of this context" do
    test "a typo in by:, recorded_by: and a scenario's actor" do
      body =
        @body
        |> String.replace("by: [:reception, :cashier]", "by: [:recepion, :cashier]")
        |> String.replace(
          ~s|"Paid", depends_on|,
          ~s|"Paid", recorded_by: :teller, depends_on|
        )
        |> String.replace("actor :cashier", "actor :recepion")

      violations = links("LinksActors", body)

      assert assert_linked(
               violations,
               "X2: command :record_payment: by: :recepion",
               "links_actors.ex",
               9
             ) =~
               "is not an actor of #{inspect(@domain)}; did you mean :reception?"

      assert assert_linked(violations, "recorded_by: :teller", "links_actors.ex", 15) =~
               "it declares [:cashier, :reception, :scheduler]"

      assert_linked(
        violations,
        ~s|X2: scenario "a second payment refused": actor :recepion|,
        "links_actors.ex",
        50
      )

      assert length(violations) == 3
    end

    test "an actor of another context" do
      violations =
        links(
          "LinksOtherContext",
          String.replace(
            @body,
            "by: [:reception, :cashier]",
            "by: [:reception, :cashier, :scheduler]"
          )
        )

      assert assert_linked(violations, "X2:", "links_other_context.ex", 9) =~
               ":scheduler is an actor of context :scheduling, not of :settlement"
    end

    test "control: the same actor passes in its own context" do
      body = """
        aggregate :slot, "Slot" do
          identity :slot_id
          command :book_slot, "Booking", by: :scheduler, emits: :slot_booked
          event :slot_booked, "Booked"
        end
      """

      assert links("LinksOwnContext", body, context: :scheduling) == []
    end
  end

  describe "X3: types and subjects are the domain's" do
    test "a field type that is no value, alone and in a list, and an unknown subject" do
      body =
        @body
        |> String.replace(
          "field :amount, :money\n      field :clinic_id",
          "field :amount, :mony\n      field :clinic_id"
        )
        |> String.replace("{:list, :money}", "{:list, :cash}")
        |> String.replace(
          "field :patient_id, :id, subject: :patient\n    end\n  end",
          "field :patient_id, :id, subject: :patinet\n    end\n  end"
        )

      violations = links("LinksTypes", body)

      assert assert_linked(
               violations,
               "X3: event :payment_recorded, field :amount",
               "links_types.ex",
               16
             ) =~
               ":mony is neither a built-in type nor a value of #{inspect(@domain)}; did you mean :money?"

      assert_linked(violations, "field :amounts: :cash", "links_types.ex", 18)

      assert assert_linked(violations, "subject :patinet", "links_types.ex", 19) =~
               "is not a subject of #{inspect(@domain)}; did you mean :patient?"

      assert length(violations) == 3
    end
  end

  # Plan DD, L3 (#286): a contract of the scheduling context, beside the settlement one
  # `@body` declares, with a unit and a field that may identify another unit.
  defp scheduling(unit, field_type, opts \\ []) do
    reads = if opts[:reads], do: ", reads: [visit: :visit_id]", else: ""

    """
      aggregate #{inspect(unit)}, "Booking" do
        identity :booking_id

        command :book, "Book", by: :scheduler, emits: :booked#{reads} do
          field :visit_id, #{field_type}
        end

        event :booked, "Booked" do
          field :visit_id, #{field_type}
        end
      end
    """
  end

  defp scheduling_links(name, body, other \\ @body) do
    links([
      {"links_settlement_#{Macro.underscore(name)}.ex", source("Settlement#{name}", other, [])},
      {"#{Macro.underscore(name)}.ex", source(name, body, context: :scheduling)}
    ])
  end

  describe "X3: a subject is on a field that comes down to one value" do
    # #808: a value made of fields says whose each of them is by its own marks, so a
    # `subject:` on the whole would mark nothing, and its author would believe it did.
    test "a field made of fields takes none, in an event and in a read model's row" do
      body =
        @body
        |> String.replace(
          "field :amounts, {:list, :money}",
          "field :amounts, {:list, :money}\n      field :contacts, {:list, :contact_ref}, subject: :patient"
        )
        # A read model that leaves: P8 reads the field too, and says nothing beside X3.
        |> String.replace(
          "projects: :payment_recorded do",
          "projects: :payment_recorded, table: \"clinic_payments\", key: :clinic_id do"
        )
        |> String.replace(
          "field :clinic_id, :id\n    field :amount, :money",
          "field :clinic_id, :id\n    field :contact, :contact, subject: :patient\n" <>
            "    field :patients, {:list, :id}, subject: :patient"
        )

      violations = for %{message: m} <- links("LinksSubjectOnFields", body), do: m

      why =
        "has subject: :patient, and its value :contact is made of fields, each with its own " <>
          "marks, so this one marks none of them; put subject: in #{inspect(@domain)}, on the " <>
          "field of :contact that identifies the subject"

      # A list of identifiers is marked by the field: each is the subject's.
      assert Enum.sort(violations) == [
               "X3: event :payment_recorded, field :contacts " <> why,
               "X3: read model :payments, field :contact " <> why
             ]
    end
  end

  describe "X3: a unit's identifier names exactly one unit or entity of the domain" do
    test "control: {:id, unit} naming a unit of another contract compiles, and refers to it" do
      assert scheduling_links("LinksUnitRef", scheduling(:booking, "{:id, :visit}")) == []

      model = EhosContract.Model.fetch(EhosContract.Fixtures.LinksUnitRef)
      event = Enum.find(model.events, &(&1.name == :booked))

      assert %{type: :id, refers_to: :visit} = Enum.find(event.fields, &(&1.name == :visit_id))
    end

    test "{:id, name} naming neither a unit nor an entity is refused, with a suggestion" do
      violations = scheduling_links("LinksUnitTypo", scheduling(:booking, "{:id, :visti}"))

      assert assert_linked(
               violations,
               "X3: event :booked, field :visit_id: {:id, :visti}",
               "links_unit_typo.ex"
             ) =~
               "names no entity of #{inspect(@domain)} and no unit of its contracts; did you " <>
                 "mean :visit?"

      assert_linked(violations, "X3: command :book, field :visit_id", "links_unit_typo.ex")
      assert length(violations) == 2
    end

    test "a name two units share is refused at the reference, naming both" do
      violations = scheduling_links("LinksUnitTwice", scheduling(:visit, "{:id, :visit}"))

      assert assert_linked(
               violations,
               "X3: event :booked, field :visit_id: {:id, :visit} names more than one",
               "links_unit_twice.ex"
             ) =~
               "unit :visit of EhosContract.Fixtures.LinksUnitTwice, unit :visit of " <>
                 "EhosContract.Fixtures.SettlementLinksUnitTwice; a reference cannot tell them " <>
                 "apart, so rename one"

      assert length(violations) == 2
    end

    test "control: two units of one name that nothing refers to are not refused" do
      assert scheduling_links("LinksUnitTwiceUnused", scheduling(:visit, ":id")) == []
    end

    test "a name an entity and a unit share is refused at the reference, naming both" do
      violations = scheduling_links("LinksUnitEntity", scheduling(:clinic, ":id"))

      assert assert_linked(
               violations,
               "X3: event :payment_recorded, field :clinic_id: {:id, :clinic} names more than one",
               "links_settlement_links_unit_entity.ex"
             ) =~ "entity :clinic, unit :clinic of EhosContract.Fixtures.LinksUnitEntity"

      assert length(violations) == 1
    end

    test "an identity typed as a unit's number is checked too, at the unit" do
      body = """
        aggregate :visit_note, "A note on a visit" do
          identity visit_id: {:id, :visti}
          command :note, "Note", by: :scheduler, emits: :noted
          event :noted, "Noted"
        end
      """

      violations = scheduling_links("LinksIdentityRef", body)

      assert assert_linked(
               violations,
               "X3: aggregate :visit_note: identity :visit_id: {:id, :visti}",
               "links_identity_ref.ex",
               4
             ) =~
               "names no entity of #{inspect(@domain)} and no unit of its contracts; did you mean :visit?"

      assert length(violations) == 1

      right = String.replace(body, ":visti", ":visit")
      assert scheduling_links("LinksIdentityRefRight", right) == []
    end

    test "A8: a command reading a unit by its identifier is refused" do
      violations =
        scheduling_links("LinksUnitRead", scheduling(:booking, "{:id, :visit}", reads: true))

      assert assert_linked(
               violations,
               "A8: command :book reads :visit by :visit_id",
               "links_unit_read.ex"
             ) =~
               "which identifies unit :visit of EhosContract.Fixtures.SettlementLinksUnitRead; " <>
                 "a command reads only an entity the application keeps, and a unit's state is its events"

      assert length(violations) == 1
    end
  end

  describe "X3: an entity's identifier names an entity of the domain" do
    test "{:id, entity} naming no entity of the domain is refused" do
      body = String.replace(@body, "{:id, :clinic}", "{:id, :clinc}")
      violations = links("LinksEntity", body)

      assert assert_linked(
               violations,
               "X3: event :payment_recorded, field :clinic_id",
               "links_entity.ex",
               17
             ) =~
               "{:id, :clinc} names no entity of #{inspect(@domain)} and no unit of its " <>
                 "contracts; did you mean :clinic?"

      assert length(violations) == 1
    end

    test "a domain service's result of a type that is no value of the domain is refused" do
      body =
        @body <>
          """
            domain_service :pricing, "Price list" do
              function :price, "Price" do
                argument :amount, :money
                returns :mony
              end
            end
          """

      violations = links("LinksServiceReturns", body)

      assert assert_linked(
               violations,
               "X3: domain service :pricing, function :price returns :mony",
               "links_service_returns.ex",
               56
             ) =~
               "which is neither a built-in type nor a value of #{inspect(@domain)}; did you mean :money?"

      assert length(violations) == 1
    end

    test "a domain service returning the identifier of an entity the domain lacks is refused" do
      body =
        @body <>
          """
            domain_service :lookup, "Lookup" do
              function :nearest, "The nearest clinic" do
                argument :city, :string
                returns {:id, :clinc}
              end
            end
          """

      violations = links("LinksServiceEntity", body)

      assert assert_linked(
               violations,
               "X3: domain service :lookup, function :nearest returns {:id, :clinc}",
               "links_service_entity.ex",
               56
             ) =~
               "which names no entity of #{inspect(@domain)} and no unit of its contracts; " <>
                 "did you mean :clinic?"

      assert length(violations) == 1
    end

    test "control: the model holds it as an :id that refers to the entity, and tags it" do
      assert links("LinksEntityRight", @body) == []
      model = EhosContract.Model.fetch(EhosContract.Fixtures.LinksEntityRight)
      event = Enum.find(model.events, &(&1.name == :payment_recorded))
      field = Enum.find(event.fields, &(&1.name == :clinic_id))

      assert %{type: :id, refers_to: :clinic} = field
      assert EhosContract.Key.tag_field?(field)
    end
  end

  describe "F8: a correlation field of a domain value rests on :id" do
    test "a value of another type, in an event and in a manager's state, is refused" do
      body =
        @body
        |> String.replace(
          "      field :patient_id, :id, subject: :patient\n    end\n  end",
          "      field :patient_id, :id, subject: :patient\n      field :clinics, :clinic_ids\n" <>
            "    end\n  end"
        )
        |> String.replace("correlate :visit_id\n", "correlate [:visit_id, :amount]\n")
        |> Kernel.<>("""
          process_manager :chase, "Chase" do
            correlate [:visit_id, :clinics, :contact]

            state do
              field :contact, :contact
            end

            starts_on :payment_recorded
          end
        """)

      violations = links("LinksTextCorrelation", body)

      assert assert_linked(
               violations,
               "F8: event :payment_recorded, field :amount tells which run of process manager " <>
                 ":visit_chase",
               "links_text_correlation.ex",
               16
             ) =~ "it is :money, which rests on :integer; correlate only on an identifier"

      assert assert_linked(
               violations,
               "field :clinics tells which run of process manager :chase",
               "links_text_correlation.ex",
               20
             ) =~ "it is :clinic_ids, which rests on {:list, :id}"

      assert assert_linked(
               violations,
               "F8: process manager :chase, state, field :contact is what it correlates on",
               "links_text_correlation.ex"
             ) =~ "it is :contact, which rests on fields of its own"
    end

    test "control: a value resting on :id, or on an entity's identifier, is a correlation field" do
      body =
        @body
        |> String.replace(
          "      field :patient_id, :id, subject: :patient\n    end\n  end",
          "      field :patient_id, :id, subject: :patient\n      field :period_id, :period_id\n" <>
            "      field :clinic, :clinic_ref\n    end\n  end"
        )
        |> String.replace("correlate :visit_id\n", "correlate [:visit_id, :period_id, :clinic]\n")

      assert links("LinksIdCorrelation", body) == []
    end
  end

  describe "F7: no domain value holding personal data where the library keeps it outside the log" do
    test "in a process manager's state, directly, through an alias and in a list, and as a scope" do
      body =
        @body
        |> String.replace(
          "    param :clinic_id, :id\n    scope :clinic_id",
          "    param :clinic_id, :contact\n    scope :clinic_id"
        )
        |> String.replace(
          "    field :clinic_id, :id\n    field :amount, :money",
          "    field :clinic_id, :contact\n    field :amount, :money"
        )
        |> Kernel.<>("""
          process_manager :chase, "Chase" do
            correlate :visit_id

            state do
              field :contact, :contact
              field :aliased, :contact_ref
              field :contacts, {:list, :contact}
              field :amount, :money
            end

            starts_on :payment_recorded
          end
        """)

      violations = links("LinksPersonalValues", body)

      assert assert_linked(
               violations,
               "F7: process manager :chase, state, field :contact is of :contact",
               "links_personal_values.ex",
               59
             ) =~
               "which holds personal data, and a process manager's state is stored outside the log"

      assert_linked(
        violations,
        "field :aliased is of :contact_ref",
        "links_personal_values.ex",
        60
      )

      assert_linked(
        violations,
        "field :contacts is of {:list, :contact}",
        "links_personal_values.ex",
        61
      )

      assert assert_linked(
               violations,
               "F7: query :payments_in_clinic, parameter :clinic_id is of :contact",
               "links_personal_values.ex",
               38
             ) =~
               "it is the query's scope, whose value is written with every authorization decision"

      # Since E9c the same scope is also refused for being made of fields (D10).
      assert_linked(
        violations,
        "D10: query :payments_in_clinic is scoped by :clinic_id, a :contact made of fields",
        "links_personal_values.ex",
        38
      )

      # :amount is of :money, which holds nothing personal: the control.
      assert length(violations) == 5
    end
  end

  describe "F5 and D11: personal data inside a domain value, where it would escape erasure" do
    test "a personal field of such a value, and a publication carrying one" do
      body =
        @body
        |> String.replace(
          "field :patient_id, :id, subject: :patient\n    end\n  end",
          "field :patient_id, :id, subject: :patient\n" <>
            "      field :carer, :contact, personal: :patient_id\n" <>
            "      field :contacts, {:list, :contact}\n    end\n  end"
        )
        |> String.replace(
          "fields: [:visit_id, :amount]",
          "fields: [:visit_id, :amount, :contacts]"
        )

      violations = links("LinksPersonalInside", body)

      assert assert_linked(
               violations,
               "F5: event :payment_recorded, field :carer is personal",
               "links_personal_inside.ex",
               20
             ) =~ ":contact holds personal data of its own, which would be sealed under"

      assert assert_linked(
               violations,
               "D11: publication :payment_recorded carries :contacts",
               "links_personal_inside.ex"
             ) =~ "which holds personal data; a copy on a broker cannot be erased"

      # Control: :contacts, not personal itself and not published before, was no problem.
      assert length(violations) == 2
    end
  end

  # #435: a key named by a domain value, so that the value's invariants hold it.
  describe "F1 and X3: an identity field typed by a domain value rests on :id" do
    test "a value of another type, or none of the domain, is refused at the unit" do
      body =
        String.replace(
          @body,
          "identity :visit_id\n",
          "identity [:visit_id, fee: :money, carer: :contact, period: :perod_id]\n"
        )

      violations = links("LinksIdentityValue", body)

      assert assert_linked(
               violations,
               "F1: aggregate :visit: identity :fee: :money rests on :integer",
               "links_identity_value.ex",
               4
             ) =~ "so a domain value typing it rests on :id"

      assert assert_linked(
               violations,
               "F1: aggregate :visit: identity :carer: :contact rests on fields of its own",
               "links_identity_value.ex"
             )

      assert assert_linked(
               violations,
               "X3: aggregate :visit: identity :period: :perod_id is neither a built-in type " <>
                 "nor a value of EhosContract.Fixtures.LinksClinic",
               "links_identity_value.ex"
             ) =~ ":period_id"

      assert length(violations) == 3
    end

    test "control: a value resting on :id types the key, and its events are tagged by it" do
      body =
        String.replace(
          @body,
          "identity :visit_id\n",
          "identity [:visit_id, period: :period_id]\n"
        )

      assert links("LinksIdentityValueRight", body) == []
      model = EhosContract.Model.fetch(EhosContract.Fixtures.LinksIdentityValueRight)
      event = Enum.find(model.events, &(&1.name == :payment_recorded))
      field = Enum.find(event.fields, &(&1.name == :period))
      values = EhosContract.Codec.values(@domain)

      assert %{type: :period_id} = field
      assert EhosContract.Key.tag_field?(field, values)
    end
  end

  # #435: a boundary matching a local event's field of a domain value, which tags the
  # appended event only when the value rests on :id.
  describe "A4: a field a boundary matches, of a domain value, rests on :id" do
    defp consulting(field) do
      @body
      |> String.replace(
        "field :clinic_id, {:id, :clinic}\n",
        "field :clinic_id, {:id, :clinic}\n        field :period, #{field}\n",
        global: false
      )
      |> Kernel.<>("""
        dcb :visit_period, "A visit's period" do
          identity [:period]
          consults :payment_recorded, match: :period
          command :close_visit_period, "Close a visit's period", by: :reception,
            emits: :visit_period_closed
          event :visit_period_closed, "Visit's period closed"
        end
      """)
    end

    test "a value of another type is refused at the consult" do
      violations = links("LinksConsultsMoney", consulting(":money"))

      assert assert_linked(
               violations,
               "A4: dcb :visit_period consults :payment_recorded matching :period, which the " <>
                 "event carries as :money, resting on :integer",
               "links_consults_money.ex"
             ) =~ "only an :id, or a domain value resting on one, tags an appended event"

      assert length(violations) == 1
    end

    test "a value made of fields is refused, saying so" do
      violations = links("LinksConsultsContact", consulting(":contact"))

      assert assert_linked(
               violations,
               "A4: dcb :visit_period consults :payment_recorded matching :period, which the " <>
                 "event carries as :contact, resting on fields of its own",
               "links_consults_contact.ex"
             )
    end

    test "control: a value resting on :id is a tag the boundary finds its events by" do
      assert links("LinksConsultsPeriod", consulting(":period_id")) == []

      # An entity's identifier is an :id as the domain keeps it.
      assert links("LinksConsultsClinicRef", consulting(":clinic_ref")) == []
    end
  end

  # Plan DD, V1 (#333): what a step does to a field of a domain value.
  describe "U3 and U4: an event's steps against the domain's values" do
    defp stepped(steps) do
      String.replace(
        @body,
        "event :payment_recorded, \"Paid\", depends_on: :payer_registry do",
        "event :payment_recorded, \"Paid\", depends_on: :payer_registry, schema_version: 2 do\n" <>
          "      field :carer, :contact, optional: true\n" <>
          "      field :period, :period_id\n" <>
          "      upcast from: 1, #{steps}"
      )
    end

    test "a value resting on an :id renamed onto, a value holding personal data or a misfit defaulted" do
      violations =
        links(
          "LinksUpcastValues",
          stepped(~s(rename: [term: :period], default: [carer: %{phone: "000"}, amount: "a lot"]))
        )

      assert assert_linked(
               violations,
               "U3: a step renames a field to :period",
               "links_upcast_values.ex"
             ) =~
               "which rests on an :id or a day, so the log tags each row with it"

      assert assert_linked(
               violations,
               "U3: a step gives a default to :carer",
               "links_upcast_values.ex"
             ) =~
               "which holds personal data"

      assert assert_linked(
               violations,
               "U4: a step gives :amount the default",
               "links_upcast_values.ex"
             ) =~
               "which is not a value of :money"

      assert length(violations) == 3
    end

    test "a list of values holding personal data, or of a misfit, defaulted" do
      body =
        @body
        |> String.replace(
          "event :payment_recorded, \"Paid\", depends_on: :payer_registry do",
          "event :payment_recorded, \"Paid\", depends_on: :payer_registry, schema_version: 2 do\n" <>
            "      field :contacts, {:list, :contact}, optional: true\n" <>
            "      upcast from: 1, default: [contacts: [%{phone: \"000\"}], amounts: [\"a lot\"]]"
        )

      violations = links("LinksUpcastLists", body)

      assert assert_linked(
               violations,
               "U3: a step gives a default to :contacts",
               "links_upcast_lists.ex"
             ) =~
               "which holds personal data"

      assert assert_linked(
               violations,
               "U4: a step gives :amounts the default",
               "links_upcast_lists.ex"
             ) =~
               "which is not a value of {:list, :money}"

      assert length(violations) == 2
    end

    test "control: a default of a value that fits it" do
      assert links("LinksUpcastValuesRight", stepped("default: [amount: 100]")) == []
    end
  end

  describe "X4: externals are the domain's" do
    test "since plan EL2, a field's issued_by naming no external; control: one naming one" do
      right =
        String.replace(
          @body,
          "field :amounts, {:list, :money}",
          "field :amounts, {:list, :money}\n      field :claim_no, :id, issued_by: :payer_registry"
        )

      assert links("LinksIssuedRight", right) == []

      violations =
        links(
          "LinksIssuedWrong",
          String.replace(right, "issued_by: :payer_registry", "issued_by: :payer_regstry")
        )

      assert assert_linked(
               violations,
               "X4: event :payment_recorded, field :claim_no: issued_by :payer_regstry is not an external",
               "links_issued_wrong.ex"
             ) =~ "did you mean :payer_registry?"
    end

    test "depends_on and calls naming no external" do
      body =
        @body
        |> String.replace("depends_on: :payer_registry", "depends_on: :payer_regsitry")
        |> String.replace("calls: :payer_registry", "calls: :bank")

      violations = links("LinksExternals", body)

      assert assert_linked(
               violations,
               "X4: event :payment_recorded: depends_on",
               "links_externals.ex",
               15
             ) =~
               "did you mean :payer_registry?"

      assert assert_linked(
               violations,
               "X4: effect :notify_payer: calls :bank",
               "links_externals.ex",
               28
             ) =~
               "is not an external of #{inspect(@domain)}; it declares [:payer_registry]"
    end
  end

  describe "D10: an actor asking a scoped query carries its scope" do
    test "an actor without the scope dimension" do
      violations =
        links(
          "LinksScope",
          String.replace(
            @body,
            "reads: :payments, by: :reception",
            "reads: :payments, by: [:reception, :cashier]"
          )
        )

      assert assert_linked(violations, "D10:", "links_scope.ex", 36) =~
               "query :payments_in_clinic is scoped by :clinic_id, and actor :cashier of " <>
                 "#{inspect(@domain)} does not carry it"

      # :reception carries it, which is the control.
      assert length(violations) == 1
    end
  end

  describe "D10: an actor issuing a scoped command carries its scope" do
    test "an actor without the scope dimension" do
      body =
        @body
        |> String.replace(
          "rejects: :paid_once do\n      field :amount, :money",
          "rejects: :paid_once, scope: :clinic_id do\n      field :clinic_id, :id\n      field :amount, :money"
        )
        |> String.replace(
          ~s|%{amount: 100, patient_id: "p-1"}|,
          ~s|%{amount: 100, patient_id: "p-1", clinic_id: "c-1"}|
        )

      violations = links("LinksCommandScope", body)

      assert assert_linked(violations, "D10:", "links_command_scope.ex", 9) =~
               "command :record_payment is scoped by :clinic_id, and actor :cashier of " <>
                 "#{inspect(@domain)} does not carry it"

      # :reception carries it, which is the control.
      assert length(violations) == 1
    end

    test "a scope typed by a value made of fields" do
      command = """
          command :contact_patient, "Contact", by: :reception, emits: :payment_recorded,
            scope: :contact do
            field :contact, :contact
          end

          command :record_payment,\
      """

      body = String.replace(@body, "    command :record_payment,", command, global: false)
      assert body != @body

      violations = links("LinksCompositeScope", body)

      assert Enum.any?(violations, fn %{message: message} ->
               message =~
                 "D10: command :contact_patient is scoped by :contact, a :contact made of fields; " <>
                   "a scope is one value"
             end),
             inspect(violations)
    end

    test "a scope typed by an alias of a value made of fields, or of a list" do
      command = """
          command :contact_patient, "Contact", by: :reception, emits: :payment_recorded,
            scope: :contact do
            field :contact, :contact_ref
          end

          command :move_patient, "Moving", by: :reception, emits: :payment_recorded,
            scope: :clinics do
            field :clinics, :clinic_ids
          end

          command :record_payment,\\
      """

      body = String.replace(@body, "    command :record_payment,", command, global: false)
      messages = Enum.map(links("LinksAliasScope", body), & &1.message)

      assert Enum.any?(
               messages,
               &(&1 =~
                   "command :contact_patient is scoped by :contact, a :contact_ref made of fields")
             )

      assert Enum.any?(
               messages,
               &(&1 =~
                   "command :move_patient is scoped by :clinics, a :clinic_ids which is a list")
             )
    end
  end

  # #697: a publication's name is built under the contract's id, which is held to the
  # namespace, so no publication is named outside it.
  describe "D11: a publication is named under the application's namespace" do
    test "control: a namespace with a dash, the domain's name: (#50)" do
      assert links("LinksDashedRight", @body, domain: inspect(@dashed), namespace: "my-shop") ==
               []
    end
  end

  describe "P8: what a read model EHOS's reader takes sends is decided" do
    # #808: in a read model with a table that is not ei: :blocked, free text leaves only
    # where the team said so, a key field leaves, and an EHOS person's sub is an id or a
    # string.
    defp exported_body(read_model) do
      body =
        String.replace(
          @body,
          """
            read_model :payments, "Payments", projects: :payment_recorded do
              field :clinic_id, :id
              field :amount, :money
            end
          """,
          read_model
        )

      assert body != @body
      body
    end

    defp p8(name, read_model) do
      for %{message: m} <- links(name, exported_body(read_model)), m =~ "P8:", do: m
    end

    test "free text nobody decided on, and an EHOS person's sub that is neither" do
      messages =
        p8("LinksExportedText", """
          read_model :payments, "Payments", projects: :payment_recorded,
            table: "clinic_payments", key: :visit_id do
            field :visit_id, {:id, :visit}
            field :clinic_id, :id
            field :note, :string
            field :notes, {:list, :string}
            field :count, :integer, ei: :ehos_person
            field :memo, :string, ei: :allowed
            field :hidden, :string, ei: :blocked
            field :handled_by, :string, ei: :ehos_person
            field :contact, :contact
            field :amount, :money
          end
        """)

      assert Enum.any?(
               messages,
               &(&1 =~
                   "P8: read model :payments, field :note holds free text, which EHOS's " <>
                     "reader would take as written. Say what it is: ei: :blocked keeps it in " <>
                     "the application, personal: when it is someone's data keeps it too, " <>
                     "ei: :allowed lets it leave because the team decided it may, " <>
                     "ei: :ehos_person sends it as a pseudonym when it holds an EHOS person's " <>
                     "sub. None moves a version")
             ),
             inspect(messages)

      assert Enum.any?(messages, &(&1 =~ "field :notes holds free text,")), inspect(messages)

      assert Enum.any?(
               messages,
               &(&1 =~
                   "P8: read model :payments, field :count is ei: :ehos_person and holds " <>
                     ":integer, and an EHOS person's sub is an :id or a :string; mark only " <>
                     "the field that holds it")
             ),
             inspect(messages)

      # Each decided field, the contact without its personal phone, and a number: the
      # controls.
      for name <- [:memo, :hidden, :handled_by, :contact, :amount, :visit_id] do
        refute Enum.any?(messages, &(&1 =~ "field #{inspect(name)} ")), inspect(messages)
      end

      assert length(messages) == 3, inspect(messages)
    end

    test "free text inside a value names its path" do
      messages =
        p8("LinksExportedPath", """
          read_model :payments, "Payments", projects: :payment_recorded,
            table: "clinic_payments", key: :visit_id do
            field :visit_id, {:id, :visit}
            field :clinic_id, :id
            field :notes, {:list, :visit_note}
          end
        """)

      assert [message] = messages
      assert message =~ "P8: read model :payments, field :notes holds free text at notes.text,"
    end

    test "a unit that is not a snake_case name" do
      read_model = """
        read_model :payments, "Payments", projects: :payment_recorded,
          table: "clinic_payments", key: :visit_id do
          field :visit_id, {:id, :visit}
          field :clinic_id, :id
          field :amount, :money
          field :deposits, {:list, :deposit}
        end
      """

      assert p8("LinksExportedUnit", read_model) == [
               "P8: read model :payments, field :deposits counts in :PLN, and EHOS's reader " <>
                 "takes a unit as a snake_case name, as :cents; name it so in the domain, or " <>
                 "mark the field ei: :blocked"
             ]

      kept = String.replace(read_model, "{:list, :deposit}", "{:list, :deposit}, ei: :blocked")
      assert p8("LinksExportedUnitKept", kept) == []
    end

    test "a key field that does not leave" do
      messages =
        p8("LinksExportedKey", """
          read_model :payments, "Payments", projects: :payment_recorded,
            table: "clinic_payments", key: [:visit_id, :code] do
            field :visit_id, {:id, :visit}
            field :clinic_id, :id
            field :code, :string, ei: :blocked
          end
        """)

      assert messages == [
               "P8: read model :payments, field :code is in the read model's key and does not " <>
                 "leave, since it is blocked, so EI could not tell its rows apart; let it " <>
                 "leave, or mark the read model ei: :blocked"
             ]
    end

    test "control: a read model blocked, or without a table, is not EHOS's reader's" do
      for {name, opts} <- [
            {"LinksExportedBlocked", ~s|table: "clinic_payments", key: :visit_id, ei: :blocked|},
            {"LinksExportedNoTable", "ei: :document"}
          ] do
        assert p8(name, """
                 read_model :payments, "Payments", projects: :payment_recorded,
                   #{opts} do
                   field :visit_id, {:id, :visit}
               field :clinic_id, :id
                   field :note, :string
                   field :count, :integer, ei: :ehos_person
                 end
               """) == []
      end
    end
  end

  describe "P9: a read model EHOS's reader takes as documents can be read as one" do
    # #808: a document view has a table, a title that leaves as one plain value of no
    # one's data, a label on each field it sends, and a referent of its own.
    defp p9(name, read_models) do
      for %{message: m} <- links(name, exported_body(read_models)), m =~ "P9:", do: m
    end

    test "a document view without a table, and a title or a date without a document" do
      assert p9("LinksDocumentNoTable", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 ei: :document do
                 field :visit_id, {:id, :visit}
                 field :clinic_id, :id
               end
             """) == [
               "P9: read model :payments is ei: :document and has no table:, so EHOS's " <>
                 "reader cannot read it; give it a table:, or leave ei: :document out"
             ]

      assert p9("LinksDocumentTitleAlone", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 table: "clinic_payments", key: :visit_id, title: :visit_id do
                 field :visit_id, {:id, :visit}
                 field :clinic_id, :id
               end
             """) == [
               "P9: read model :payments has title: :visit_id and is neither ei: :document nor " <>
                 "ei: :transcript; a title is a document's, so mark the read model with one of " <>
                 "them or leave title: out"
             ]

      assert p9("LinksDocumentDateAlone", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 table: "clinic_payments", key: :visit_id, date: :paid_on do
                 field :visit_id, {:id, :visit}
                 field :clinic_id, :id
                 field :paid_on, :date
               end
             """) == [
               "P9: read model :payments has date: :paid_on and is neither ei: :document nor " <>
                 "ei: :transcript; a date is a document's, so mark the read model with one of " <>
                 "them or leave date: out"
             ]
    end

    test "a read model of transcripts is held to all of it, by the mark its author wrote" do
      assert p9("LinksTranscriptNoTable", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 ei: :transcript do
                 field :visit_id, {:id, :visit}
                 field :clinic_id, :id
               end
             """) == [
               "P9: read model :payments is ei: :transcript and has no table:, so EHOS's " <>
                 "reader cannot read it; give it a table:, or leave ei: :transcript out"
             ]

      assert [title, date, label] =
               p9("LinksTranscriptFields", """
                 read_model :payments, "Payments", projects: :payment_recorded,
                   table: "clinic_payments", key: :visit_id, ei: :transcript,
                   title: :clinic_id, date: :visit_id do
                   field :visit_id, {:id, :visit}, label: "Visit"
                   field :clinic_id, :id
                 end
               """)

      assert title =~ "has title: :clinic_id, which names a field that leaves as a pseudonym"

      assert date =~
               "has date: :visit_id, which names a field that is not a :date or a :timestamp"

      assert label =~ "field :clinic_id leaves in a document and has no label:"

      module = EhosContract.Fixtures.LinksTranscriptTwice

      assert p9("LinksTranscriptTwice", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 table: "clinic_payments", key: :visit_id, ei: :document do
                 field :visit_id, {:id, :visit}, label: "Visit"
                 field :clinic_id, :id, label: "Clinic"
               end

               read_model :visits, "Visits", projects: :payment_recorded,
                 table: "clinic_visits", key: :visit_id, ei: :transcript do
                 field :visit_id, {:id, :visit}, label: "Visit"
               end
             """) == [
               "P9: read model :visits of #{inspect(module)}, ei: :transcript, is keyed by " <>
                 ":visit, as read model :payments of #{inspect(module)}, ei: :document, is; a " <>
                 "reference to :visit would have two titles, so key one of them otherwise or " <>
                 "leave its ei: out"
             ]
    end

    test "control: a read model of transcripts with its table, its title, its date and its labels" do
      assert p9("LinksTranscriptRight", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 table: "clinic_payments", key: :visit_id, ei: :transcript, title: :visit_id,
                 date: :paid_on do
                 field :visit_id, {:id, :visit}, label: "Visit"
                 field :clinic_id, :id, label: "Clinic"
                 field :paid_on, :date, label: "Paid on"
               end
             """) == []
    end

    test "a title that is not one plain value of no one's data" do
      for {title, why} <- [
            {:nothing, "names no field of the read model"},
            {:hidden, "names a field that does not leave"},
            {:contact, "names a field that is not one value"},
            {:patient_name, "names a field of someone's personal data"},
            {:clinic_id, "names a field that leaves as a pseudonym"}
          ] do
        name = "LinksDocumentTitle" <> Macro.camelize(Atom.to_string(title))

        assert p9(name, """
                 read_model :payments, "Payments", projects: :payment_recorded,
                   table: "clinic_payments", key: :visit_id, ei: :document,
                   title: #{inspect(title)} do
                   field :visit_id, {:id, :visit}, label: "Visit"
                   field :clinic_id, :id, label: "Clinic"
                   field :hidden, :string, ei: :blocked
                   field :contact, :contact, label: "Contact"
                   field :patient_id, :id, subject: :patient, label: "Patient"
                   field :patient_name, :string, personal: :patient_id, ei: :allowed,
                     label: "Patient's name"
                 end
               """) == [
                 "P9: read model :payments has title: #{inspect(title)}, which #{why}; a " <>
                   "document's title is shown wherever another document refers to it, so it " <>
                   "is a field that leaves as it is, one plain value of no one's personal data"
               ]
      end
    end

    test "a date that is not one plain date" do
      for {date, why} <- [
            {:nothing, "names no field of the read model"},
            {:hidden_on, "names a field that does not leave"},
            {:born_on, "names a field that does not leave"},
            {:contact, "names a field that is not one value"},
            {:clinic_id, "names a field that is not a :date or a :timestamp"},
            {:seen_on, "names a field that leaves as a pseudonym"}
          ] do
        assert p9("LinksDocumentDate" <> Macro.camelize(Atom.to_string(date)), dated(date)) == [
                 "P9: read model :payments has date: #{inspect(date)}, which #{why}; a " <>
                   "document's date is a field that leaves as it is, one :date or :timestamp, " <>
                   "and one of someone's personal data leaves with ei: :allowed"
               ]
      end
    end

    test "control: a date through a domain value, a timestamp, and a personal one that leaves" do
      for date <- [:settled_on, :paid_at, :met_on] do
        assert p9("LinksDocumentDate" <> Macro.camelize(Atom.to_string(date)), dated(date)) == []
      end
    end

    defp dated(date) do
      """
        read_model :payments, "Payments", projects: :payment_recorded,
          table: "clinic_payments", key: :visit_id, ei: :document, date: #{inspect(date)} do
          field :visit_id, {:id, :visit}, label: "Visit"
          field :clinic_id, :id, label: "Clinic"
          field :hidden_on, :date, ei: :blocked
          field :contact, :contact, label: "Contact"
          field :patient_id, :id, subject: :patient, label: "Patient"
          field :born_on, :date, personal: :patient_id, label: "Born on"
          field :met_on, :date, personal: :patient_id, ei: :allowed, label: "Met on"
          field :seen_on, :date, subject: :patient, label: "Seen on"
          field :settled_on, :settled_on, optional: true, label: "Settled on"
          field :paid_at, :timestamp, label: "Paid at"
        end
      """
    end

    test "a field a document sends without a label" do
      assert p9("LinksDocumentLabel", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 table: "clinic_payments", key: :visit_id, ei: :document, title: :visit_id do
                 field :visit_id, {:id, :visit}, label: "Visit"
                 field :clinic_id, :id
                 field :note, :string, ei: :blocked
                 field :fee, :fee
               end
             """) == [
               "P9: read model :payments, field :clinic_id leaves in a document and has no " <>
                 "label:, which EHOS shows beside its value; give it one",
               # Its value's label is the export document's alone: a page shows the field's.
               "P9: read model :payments, field :fee leaves in a document and has no " <>
                 "label:, which EHOS shows beside its value; give it one"
             ]
    end

    test "two document views keyed by one referent" do
      module = EhosContract.Fixtures.LinksDocumentTwice

      assert p9("LinksDocumentTwice", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 table: "clinic_payments", key: :visit_id, ei: :document do
                 field :visit_id, {:id, :visit}, label: "Visit"
                 field :clinic_id, :id, label: "Clinic"
               end

               read_model :visits, "Visits", projects: :payment_recorded,
                 table: "clinic_visits", key: :visit_id, ei: :document do
                 field :visit_id, {:id, :visit}, label: "Visit"
               end
             """) == [
               "P9: read model :visits of #{inspect(module)}, ei: :document, is keyed by " <>
                 ":visit, as read model :payments of #{inspect(module)}, ei: :document, is; a " <>
                 "reference to :visit would have two titles, so key one of them otherwise or " <>
                 "leave its ei: out"
             ]
    end

    test "control: a document view with its table, its title and its labels" do
      assert p9("LinksDocumentRight", """
               read_model :payments, "Payments", projects: :payment_recorded,
                 table: "clinic_payments", key: :visit_id, ei: :document, title: :visit_id do
                 field :visit_id, {:id, :visit}, label: "Visit"
                 field :clinic_id, :id, label: "Clinic"
                 field :note, :string, ei: :blocked
                 field :amount, :money, label: "Amount"
               end

               read_model :visits, "Visits", projects: :payment_recorded,
                 table: "clinic_visits", key: :visit_id, ei: :blocked do
                 field :visit_id, {:id, :visit}
               end
             """) == []
    end
  end

  describe "P6: a read model's key field is one value" do
    # #472: a key is its table's primary key, so a domain value made of fields, or one
    # that is a list, through an alias as well, cannot be a key field.
    test "a key field typed by a value made of fields, an alias of one, or a list value" do
      read_model = """
        read_model :payments, "Payments", projects: :payment_recorded,
          table: "clinic_payments", key: [:period, :contact, :alias, :clinics] do
          field :clinic_id, :id
          field :period, :period_id
          field :contact, :contact
          field :alias, :contact_ref
          field :clinics, :clinic_ids
          field :amount, :money
        end
      """

      body =
        String.replace(
          @body,
          """
            read_model :payments, "Payments", projects: :payment_recorded do
              field :clinic_id, :id
              field :amount, :money
            end
          """,
          read_model
        )

      assert body != @body

      messages = "LinksTableKey" |> links(body) |> Enum.map(& &1.message)

      for {name, type, shape} <- [
            {:contact, :contact, "made of fields"},
            {:alias, :contact_ref, "made of fields"},
            {:clinics, :clinic_ids, "which is a list"}
          ] do
        assert Enum.any?(
                 messages,
                 &(&1 =~
                     "P6: read model :payments has #{inspect(name)} in its key, a " <>
                       "#{inspect(type)} #{shape}; a key field is one value")
               ),
               inspect(messages)
      end

      # :period, a :period_id resting on :id, is one value: the control.
      refute Enum.any?(messages, &(&1 =~ "has :period in its key")), inspect(messages)
    end

    # One read model's reset/0 would delete the other's rows.
    test "two contracts keeping read models in one table" do
      body = fn unit ->
        """
          aggregate :#{unit}, "#{unit}" do
            identity :#{unit}_id
            command :open_#{unit}, "Open", by: :reception, emits: :#{unit}_opened
            event :#{unit}_opened, "Opened"
          end

          read_model :#{unit}s, "#{unit}s", projects: :#{unit}_opened,
            table: "clinic_shared", key: :#{unit}_id do
            field :#{unit}_id, :id
          end
        """
      end

      messages =
        [
          {"links_shared_a.ex", source("LinksSharedA", body.("desk"), [])},
          {"links_shared_b.ex", source("LinksSharedB", body.("room"), [])}
        ]
        |> links()
        |> Enum.map(& &1.message)

      assert Enum.any?(
               messages,
               &(&1 =~
                   "P6: read model :rooms of EhosContract.Fixtures.LinksSharedB keeps its rows " <>
                     "in table \"clinic_shared\", as read model :desks of " <>
                     "EhosContract.Fixtures.LinksSharedA does")
             ),
             inspect(messages)

      # The first to name the table is not refused: one message, about the second.
      assert length(messages) == 1, inspect(messages)
    end
  end

  describe "P7: a query's param is of a shape a query string carries" do
    # #618: OpenAPI describes a param as `form` or `deepObject`, and the Plug reads it so;
    # neither has a form for a list of values made of fields, a list of lists, or a value
    # with a field that is not one value, through an alias as well.
    test "a list of values made of fields, a list of lists, a value with a list or a value in it" do
      params = """
          param :clinic_id, :id
          param :contacts, {:list, :contact}
          param :aliases, {:list, :contact_ref}
          param :lists, {:list, :clinic_ids}
          param :grid, {:list, {:list, :id}}
          param :need, :visit_need
          param :referral, :referral
          param :contact, :contact, optional: true
          param :clinics, :clinic_ids
          param :periods, {:list, :period_id}
          scope :clinic_id
      """

      body = String.replace(@body, "    param :clinic_id, :id\n    scope :clinic_id\n", params)
      assert body != @body

      violations = links("LinksQueryParams", body)
      messages = Enum.map(violations, & &1.message)

      for {name, type, shape} <- [
            {:contacts, {:list, :contact}, "which is a list of values made of fields"},
            {:aliases, {:list, :contact_ref}, "which is a list of values made of fields"},
            {:lists, {:list, :clinic_ids}, "which is a list of lists"},
            {:grid, {:list, {:list, :id}}, "which is a list of lists"},
            {:need, :visit_need, "whose field :clinic_ids is a list"},
            {:referral, :referral, "whose field :contact is made of fields"}
          ] do
        assert Enum.any?(
                 messages,
                 &(&1 =~
                     "P7: query :payments_in_clinic has param #{inspect(name)}, a " <>
                       "#{inspect(type)}, #{shape}; a query string carries one value")
               ),
               inspect(messages)
      end

      # One value, a value made of fields of one value each, and a list of one value
      # each, through an alias as well: the controls.
      assert length(violations) == 6, inspect(messages)
      assert assert_linked(violations, "P7:", "links_query_params.ex", 39) =~ ":contacts"
    end
  end
end
