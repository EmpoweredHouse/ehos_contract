defmodule EhosContract.GraphRenderer.BusinessFixtures do
  @moduledoc false
  # Invented test material: a bicycle workshop, written by hand as `graph.v1` documents for the
  # business description's tests (#807). No case study of the sandbox holds all of it, and these
  # tests have no engine, so it is built here: a domain document, three contracts (two in one
  # context) and a process module, with a contract and a process module the domain names but the
  # set leaves out. Between them they hold every statement the description writes:
  #
  #   * terms with words to avoid and a translation; a value with a unit and one with labelled
  #     members; a context map; a system actor standing for an external; the seed;
  #   * a unit with states, a final one, a first state and moves; a rule; decisions with who
  #     makes them, `actor_is`, statuses, refusals and a constraint of their own; a fact people
  #     record, with an example (`record`);
  #   * a policy taking another contract's event; a process manager with two ways in that issue,
  #     set and cancel, a timer that waits and one that rings at a time the run holds, and a rule
  #     of its own; an effect asking an external by an operation's label, and one asking nothing;
  #   * a query with a rule and an example; a domain service with a function and its rule;
  #   * a description on a contract, a command, an event, a query and a process; a deadline and a
  #     promise not yet confirmed; a `source` on every node; one unlabelled command; one label in
  #     Polish with an "ą".
  #
  # `split/1` and `pruned/1` give the domain service in the two other shapes a document can hold
  # it in (#599): its functions as nodes of their own, and that with those nodes pruned away.

  @schema "ehos_contract.graph.v1"
  @source "Workshop brief, REQ-7"
  @domain "Workshop.Domain"

  @repairs "context:Workshop.Domain:repairs"
  @parts "context:Workshop.Domain:parts"
  @mechanic "actor:Workshop.Domain:mechanic"
  @customer "actor:Workshop.Domain:customer"
  @gateway "actor:Workshop.Domain:gateway"
  @seed "actor:Workshop.Domain:seed"
  @payments "external:Workshop.Domain:payments"
  @repair "process:workshop.repair"

  @doc "The whole set: the domain, the three contracts and the process module."
  def documents, do: [domain(), jobs(), quotes(), stock(), repair()]

  @doc "The domain document."
  def domain do
    %{
      "schema" => @schema,
      "kind" => "domain",
      "domain" => @domain,
      "name" => "workshop",
      "language" => "en",
      "code_language" => "en",
      "time_zone" => "Europe/Warsaw",
      "version" => "a1",
      "digest" => "b1",
      "nodes" =>
        complete("domain_document", "nodes", %{
          "subdomain" => [
            node("subdomain:Workshop.Domain:bicycle_repairs", "Bicycle repairs", %{
              "type" => "core"
            }),
            node("subdomain:Workshop.Domain:spare_parts", "Spare parts", %{"type" => "supporting"})
          ],
          "context" => [
            node(@repairs, "Repairs", %{
              "subdomain" => "subdomain:Workshop.Domain:bicycle_repairs",
              "terms" => [
                term("Job", "A bike taken in for a repair",
                  avoid: [%{"text" => "Ticket", "reason" => "a ticket is the customer's receipt"}],
                  translations: [
                    %{
                      "language" => "pl",
                      "text" => "Zlecenie",
                      "definition" => "Rower przyjęty do naprawy",
                      "avoid" => []
                    }
                  ]
                )
              ]
            }),
            node(@parts, "Parts", %{
              "subdomain" => "subdomain:Workshop.Domain:spare_parts",
              "terms" => [term("Spare part", "A part kept in stock to fit a bike")]
            })
          ],
          "contract" => [
            contract_node("workshop.jobs", @repairs),
            contract_node("workshop.quotes", @repairs),
            contract_node("workshop.stock", @parts),
            contract_node("workshop.loyalty", @parts)
          ],
          "process" => [
            node(@repair, "A repair, from booking to collection", %{
              "module" => "Workshop.Processes.Repair",
              "correlate" => ["job_id"],
              "description" => "How a bike goes through the workshop."
            }),
            node("process:workshop.warranty", "A warranty claim", %{
              "module" => "Workshop.Processes.Warranty",
              "correlate" => ["claim_id"]
            })
          ],
          "actor" => [
            domain_actor(@mechanic, "Mechanic", "human",
              responsibilities: [
                %{
                  "name" => "safe_repairs",
                  "label" => "Repairs bikes safely",
                  "source" => @source
                }
              ]
            ),
            domain_actor(@customer, "Customer", "human"),
            domain_actor(@gateway, "Payment gateway", "system"),
            domain_actor(@seed, "Seed", "seed")
          ],
          "external" => [payments()],
          "subject" => [node("subject:Workshop.Domain:customer", "Customer")],
          "value" => [
            node("value:Workshop.Domain:repair_minutes", "Repair time", %{
              "context" => @repairs,
              "type" => "integer",
              "unit" => "minutes",
              "fields" => [],
              "invariants" => [
                %{
                  "name" => "positive",
                  "label" => "A repair time is more than zero minutes",
                  "source" => @source,
                  "satisfied_by" => [15],
                  "violated_by" => [0]
                }
              ]
            }),
            node("value:Workshop.Domain:priority", "Priority", %{
              "type" => %{
                "enum" => [
                  %{"value" => "same_day", "label" => "Same day"},
                  %{"value" => "this_week", "label" => "This week"}
                ]
              },
              "fields" => [],
              "invariants" => []
            }),
            node("value:Workshop.Domain:job_reference", "Job reference", %{
              "type" => "string",
              "fields" => [],
              "invariants" => []
            })
          ]
        }),
      "relations" =>
        complete("domain_document", "relations", %{
          "customer_supplier" => [rel("customer_supplier", @parts, @repairs)],
          "backed_by" => [rel("backed_by", @gateway, @payments)]
        })
    }
  end

  @doc "The contract that takes a bike in and hands it back."
  def jobs do
    c = "workshop.jobs"
    unit = "unit:#{c}:job"
    pm = "process_manager:#{c}:collection_chase"
    reminder = "timer:#{c}:collection_chase:reminder"
    deadline = "timer:#{c}:collection_chase:deadline"

    [book, start, return, remind] =
      Enum.map(~w(book_job start_repair return_bike remind_customer), &"command:#{c}:#{&1}")

    [booked_e, started_e, returned_e, note_e] =
      Enum.map(~w(job_booked repair_started bike_returned note_added), &"event:#{c}:#{&1}")

    paid = "event:workshop.quotes:payment_taken"
    [booked, in_repair, done] = Enum.map(~w(booked in_repair done), &"status:#{c}:job:#{&1}")
    once = "invariant:#{c}:unit:job:booked_once"
    assigned = "constraint:#{c}:command:start_repair:mechanic_assigned"
    policy = "policy:#{c}:return_when_paid"
    deposit = "effect:#{c}:charge_deposit"
    thanks = "effect:#{c}:say_thanks"
    open = "query:#{c}:open_jobs"

    contract(
      c,
      @repairs,
      "Takes a bike in, repairs it, and hands it back.",
      %{
        "unit" => [unit(unit, "Job")],
        "status" => [
          node(booked, "Booked", %{"unit" => unit}),
          node(in_repair, "In repair", %{"unit" => unit}),
          node(done, "Done", %{"unit" => unit, "final" => true})
        ],
        "invariant" => [
          node(once, "A job is booked once", %{"of" => unit}),
          node(
            "invariant:#{c}:process_manager:collection_chase:one_job",
            "A run chases one job",
            %{"of" => pm}
          )
        ],
        "constraint" => [
          node(assigned, "A mechanic is assigned", %{"of" => start}),
          node("constraint:#{c}:query:open_jobs:not_returned", "Only bikes not yet returned", %{
            "of" => open
          })
        ],
        "command" => [
          command(book, "Book a bike in", unit, %{
            "description" => "Takes a bike in for a repair",
            "actor_is" => "customer_id",
            "fields" => [field("customer_id"), field("job_id")]
          }),
          command(start, "Start the repair", unit),
          command(return, "Hand the bike back", unit),
          command(remind, nil, unit)
        ],
        "event" => [
          event(booked_e, "Job booked", unit),
          event(started_e, "Repair started", unit),
          event(returned_e, "Bike returned", unit),
          event(note_e, "Note added", unit, %{
            "description" => "What the mechanic saw on the bike"
          }),
          event(paid, "Payment taken", "unit:workshop.quotes:quote")
        ],
        "policy" => [
          node(policy, "Return the bike once it is paid", %{"delivery" => "in_transaction"})
        ],
        "process_manager" => [
          node(pm, "Collection chase", %{
            "state" => [field("job_id")],
            "correlate" => ["job_id"],
            "delivery" => "at_least_once"
          })
        ],
        "timer" => [
          node(reminder, "Reminder", %{
            "process_manager" => pm,
            "wait" => %{"amount" => 2, "unit" => "day"}
          }),
          node(deadline, "Collection deadline", %{"process_manager" => pm, "at" => "collect_by"})
        ],
        "effect" => [
          node(deposit, "Charge a deposit", %{"delivery" => "at_least_once"}),
          node(thanks, "Say thanks", %{"delivery" => "at_least_once"})
        ],
        "query" => [
          node(open, "Open jobs", %{
            "description" => "The bikes in the workshop now",
            "params" => [],
            "returns" => %{"type" => %{"list" => "job"}, "required" => true}
          })
        ],
        "domain_service" => [
          node("domain_service:#{c}:repair_time", "Repair time", %{
            "functions" => [
              %{
                "name" => "estimate",
                "label" => "Estimate a repair",
                "arguments" => [field("job_id")],
                "returns" => %{"type" => "integer", "required" => true},
                "rules" => [
                  %{
                    "name" => "at_least_fifteen",
                    "label" => "Every repair takes at least 15 minutes",
                    "source" => @source,
                    "examples" => [%{"arguments" => ["job-1"], "result" => 15}]
                  }
                ]
              }
            ]
          })
        ],
        "actor" => [
          actor(@mechanic, "Mechanic", "human"),
          actor(@customer, "Customer", "human"),
          actor(@seed, "Seed", "seed")
        ],
        "external" => [payments()],
        "context" => [node(@repairs, "Repairs")]
      },
      %{
        "emits" => [
          rel("emits", book, booked_e),
          rel("emits", start, started_e),
          rel("emits", return, returned_e)
        ],
        "may_issue" => [
          rel("may_issue", @customer, book),
          rel("may_issue", @seed, book),
          rel("may_issue", @mechanic, start),
          rel("may_issue", @mechanic, return)
        ],
        "may_record" => [rel("may_record", @mechanic, note_e)],
        "allowed_in" => [rel("allowed_in", start, booked), rel("allowed_in", return, in_repair)],
        "refused_on" => [
          rel("refused_on", book, once, %{"actor_is" => true}),
          rel("refused_on", start, assigned),
          rel("refused_on", start, once, %{"outside_from" => true})
        ],
        "enters" => [rel("enters", booked_e, booked)],
        "transition" => [
          rel("transition", booked, in_repair, %{"event" => started_e}),
          rel("transition", in_repair, done, %{"event" => returned_e})
        ],
        "handled_by" => [
          rel("handled_by", paid, policy),
          rel("handled_by", booked_e, deposit),
          rel("handled_by", returned_e, thanks),
          rel("handled_by", started_e, pm),
          rel("handled_by", returned_e, pm)
        ],
        "starts" => [rel("starts", booked_e, pm)],
        "ends" => [rel("ends", returned_e, pm)],
        "issues" => [
          rel("issues", policy, return),
          rel("issues", pm, remind, %{"on" => started_e, "phase" => "run"}),
          rel("issues", pm, remind, %{"on" => reminder, "phase" => "run"})
        ],
        "sets" => [
          rel("sets", pm, reminder, %{"on" => booked_e, "phase" => "start"}),
          rel("sets", pm, deadline, %{"on" => started_e, "phase" => "run"})
        ],
        "cancels" => [rel("cancels", pm, reminder, %{"on" => returned_e, "phase" => "run"})],
        "fires" => [rel("fires", reminder, remind), rel("fires", deadline, return)],
        "calls" => [rel("calls", deposit, @payments, %{"operation" => "charge_card"})],
        "may_ask" => [rel("may_ask", @mechanic, open)]
      },
      %{
        "unit" => [
          unit_scenario("a customer books a bike in", unit, book),
          unit_scenario("a job is not booked twice", unit, book),
          unit_scenario("a mechanic starts the repair", unit, start)
        ],
        "record" => [
          %{
            "id" => "scenario:#{c}:worn_chain",
            "description" => "a mechanic notes a worn chain",
            "target" => unit,
            "covers" => [],
            "given" => [],
            "record" => %{
              "event" => note_e,
              "data" => %{"job_id" => "job-1", "note_text" => "worn"}
            },
            "expect" => %{}
          }
        ],
        "policy" => [
          %{
            "id" => "scenario:#{c}:paid_bike",
            "description" => "a taken payment hands the bike back",
            "target" => policy,
            "covers" => [],
            "event" => %{"event" => paid, "data" => %{"quote_id" => "quote-1"}},
            "issues" => [],
            "illustrates" => []
          }
        ],
        "process_manager" => [
          %{
            "id" => "scenario:#{c}:chased",
            "description" => "a booked job is chased after two days",
            "target" => pm,
            "covers" => [],
            "given" => [],
            "trigger" => %{},
            "phase" => "start",
            "issues" => [],
            "sets" => [],
            "cancels" => [],
            "illustrates" => []
          }
        ],
        "query" => [
          %{
            "id" => "scenario:#{c}:open",
            "description" => "open jobs list the bikes not yet returned",
            "target" => open,
            "covers" => [],
            "given" => [],
            "params" => %{},
            "illustrates" => []
          }
        ]
      }
    )
  end

  @doc "The contract of a quote, the second of its context; it has no description."
  def quotes do
    c = "workshop.quotes"
    unit = "unit:#{c}:quote"
    [draft, accepted] = Enum.map(~w(draft accepted), &"status:#{c}:quote:#{&1}")

    [drafted_e, accepted_e, paid] =
      Enum.map(~w(quote_drafted quote_accepted payment_taken), &"event:#{c}:#{&1}")

    [draft_q, accept_q] = Enum.map(~w(draft_quote accept_quote), &"command:#{c}:#{&1}")

    contract(
      c,
      @repairs,
      nil,
      %{
        "unit" => [unit(unit, "Quote")],
        "status" => [
          node(draft, "Draft", %{"unit" => unit}),
          node(accepted, "Accepted", %{"unit" => unit})
        ],
        "invariant" => [
          node("invariant:#{c}:unit:quote:accepted_once", "A quote is accepted once", %{
            "of" => unit
          })
        ],
        "command" => [
          command(draft_q, "Draft a quote", unit),
          command(accept_q, "Accept the quote", unit)
        ],
        "event" => [
          event(drafted_e, "Quote drafted", unit),
          event(accepted_e, "Quote accepted", unit),
          event(paid, "Payment taken", unit)
        ],
        "actor" => [
          actor(@mechanic, "Mechanic", "human"),
          actor(@customer, "Customer", "human"),
          actor(@gateway, "Payment gateway", "system")
        ],
        "context" => [node(@repairs, "Repairs")]
      },
      %{
        "emits" => [rel("emits", draft_q, drafted_e), rel("emits", accept_q, accepted_e)],
        "may_issue" => [
          rel("may_issue", @mechanic, draft_q),
          rel("may_issue", @customer, accept_q)
        ],
        "may_record" => [rel("may_record", @gateway, paid)],
        "allowed_in" => [rel("allowed_in", accept_q, draft)],
        "refused_on" => [rel("refused_on", accept_q, "invariant:#{c}:unit:quote:accepted_once")],
        "enters" => [rel("enters", drafted_e, draft)],
        "transition" => [rel("transition", draft, accepted, %{"event" => accepted_e})]
      },
      %{}
    )
  end

  @doc "The contract of the spare parts, in the other context."
  def stock do
    c = "workshop.stock"
    unit = "unit:#{c}:part"
    [ordered, in_stock] = Enum.map(~w(ordered in_stock), &"status:#{c}:part:#{&1}")
    [ordered_e, received_e] = Enum.map(~w(part_ordered part_received), &"event:#{c}:#{&1}")
    [order, receive] = Enum.map(~w(order_part receive_part), &"command:#{c}:#{&1}")

    contract(
      c,
      @parts,
      "Keeps the spare parts the workshop fits.",
      %{
        "unit" => [unit(unit, "Spare part")],
        "status" => [
          node(ordered, "Ordered", %{"unit" => unit}),
          node(in_stock, "In stock", %{"unit" => unit})
        ],
        "command" => [
          command(order, "Zamów z wysyłką", unit),
          command(receive, "Receive a part", unit)
        ],
        "event" => [
          event(ordered_e, "Part ordered", unit),
          event(received_e, "Part received", unit)
        ],
        "actor" => [actor(@mechanic, "Mechanic", "human")],
        "context" => [node(@parts, "Parts")]
      },
      %{
        "emits" => [rel("emits", order, ordered_e), rel("emits", receive, received_e)],
        "may_issue" => [rel("may_issue", @mechanic, order), rel("may_issue", @mechanic, receive)],
        "allowed_in" => [rel("allowed_in", receive, ordered)],
        "enters" => [rel("enters", ordered_e, ordered)],
        "transition" => [rel("transition", ordered, in_stock, %{"event" => received_e})]
      },
      %{
        "unit" => [unit_scenario("a mechanic orders a chain", unit, order)]
      }
    )
  end

  @doc "The process module of a repair."
  def repair do
    promise = "promise:workshop.repair:returned_within_a_week"
    stages = Enum.map(~w(intake repair collection), &"stage:workshop.repair:#{&1}")
    [intake, repairing, collection] = stages

    process_event = fn id, label, stage, extra ->
      Map.merge(
        node(id, label, %{
          "contract" => "contract:workshop.jobs",
          "stage" => stage,
          "type" => "workshop.jobs." <> name(id)
        }),
        extra
      )
    end

    %{
      "schema" => @schema,
      "kind" => "process",
      "process" => "workshop.repair",
      "module" => "Workshop.Processes.Repair",
      "domain" => @domain,
      "label" => "A repair, from booking to collection",
      "description" => "How a bike goes through the workshop.",
      "version" => "a4",
      "digest" => "b4",
      "nodes" =>
        complete("process_document", "nodes", %{
          "process" => [
            node(@repair, "A repair, from booking to collection", %{
              "correlate" => ["job_id"],
              "deadline" => %{"amount" => 7, "unit" => "day", "unverified" => true},
              "description" => "How a bike goes through the workshop."
            })
          ],
          "stage" => [
            node(intake, "Intake", %{"process" => @repair}),
            node(repairing, "Repair", %{"process" => @repair}),
            node(collection, "Collection", %{"process" => @repair})
          ],
          "promise" => [
            node(promise, nil, %{
              "process" => @repair,
              "within" => %{"amount" => 7, "unit" => "day"},
              "unverified" => true
            })
          ],
          "event" => [
            process_event.("event:workshop.jobs:job_booked", "Job booked", intake, %{}),
            process_event.(
              "event:workshop.jobs:repair_started",
              "Repair started",
              repairing,
              %{}
            ),
            process_event.("event:workshop.jobs:bike_returned", "Bike returned", collection, %{
              "terminal" => true
            })
          ],
          "contract" => [contract_node("workshop.jobs", @repairs)],
          "context" => [node(@repairs, "Repairs")],
          "actor" => [actor(@mechanic, "Mechanic", "human")]
        }),
      "relations" =>
        complete("process_document", "relations", %{
          "accountable_for" => [rel("accountable_for", @mechanic, @repair)],
          "opens" => [rel("opens", "event:workshop.jobs:job_booked", promise)],
          "fulfils" => [rel("fulfils", "event:workshop.jobs:bike_returned", promise)]
        })
    }
  end

  @doc """
  The set with the domain service in #599's shape: its functions and their rules as nodes of
  their own, `domain_service_function` and `domain_service_rule`, and `functions` empty.
  """
  def split(documents) do
    Enum.map(documents, fn
      %{"kind" => "contract", "nodes" => %{"domain_service" => services} = nodes} = doc ->
        functions =
          for s <- services, f <- s["functions"] do
            id = "domain_service_function:#{doc["contract"]}:#{name(s["id"])}:#{f["name"]}"

            {Map.merge(Map.drop(f, ["rules"]), %{"id" => id, "of" => s["id"], "source" => @source}),
             f["rules"]}
          end

        rules =
          for {function, rules} <- functions, rule <- rules do
            Map.merge(rule, %{
              "id" => "domain_service_rule:#{name(function["id"])}:#{rule["name"]}",
              "of" => function["id"]
            })
          end

        nodes =
          Map.merge(nodes, %{
            "domain_service" => Enum.map(services, &Map.put(&1, "functions", [])),
            "domain_service_function" => Enum.map(functions, &elem(&1, 0)),
            "domain_service_rule" => rules
          })

        %{doc | "nodes" => nodes}

      doc ->
        doc
    end)
  end

  @doc "The split shape pruned by a schema that does not know its kinds: `functions` empty, alone."
  def pruned(documents) do
    documents
    |> split()
    |> Enum.map(fn
      %{"kind" => "contract"} = doc ->
        update_in(doc["nodes"], &Map.drop(&1, ["domain_service_function", "domain_service_rule"]))

      doc ->
        doc
    end)
  end

  # ---- for the tests ------------------------------------------------------------------------------

  @doc "The engine's fixture documents, as sets of one domain each: billing, fulfilment, ledger, lending."
  def engine_sets do
    EhosContract.GraphRenderer.Fixtures.names()
    |> Enum.map(&EhosContract.GraphRenderer.Fixtures.document/1)
    |> Enum.group_by(& &1["domain"])
    |> Enum.filter(fn {_domain, docs} -> Enum.count(docs, &(&1["kind"] == "domain")) == 1 end)
    |> Enum.sort()
  end

  @doc "`documents` with `old` replaced by `new` in every string, keys included: a rename in code."
  def rename(documents, old, new), do: replace(documents, old, new)

  defp replace(map, old, new) when is_map(map),
    do: Map.new(map, fn {key, value} -> {replace(key, old, new), replace(value, old, new)} end)

  defp replace(list, old, new) when is_list(list), do: Enum.map(list, &replace(&1, old, new))
  defp replace(text, old, new) when is_binary(text), do: String.replace(text, old, new)
  defp replace(other, _old, _new), do: other

  @doc "`documents` with `fun` applied to the document of `kind` named `name`."
  def update(documents, kind, name, fun) do
    Enum.map(documents, fn doc ->
      if doc["kind"] == kind and (kind == "domain" or doc[kind] == name), do: fun.(doc), else: doc
    end)
  end

  @doc "`documents` with `fun` applied to the node `id`, wherever a document holds it."
  def update_node(documents, id, fun) do
    Enum.map(documents, fn doc ->
      update_in(doc["nodes"], fn nodes ->
        Map.new(nodes, fn {kind, list} ->
          {kind, Enum.map(list, &if(&1["id"] == id, do: fun.(&1), else: &1))}
        end)
      end)
    end)
  end

  @prose ~w(label text definition description unavailable_looks_like reason language)

  @doc """
  The words of the code in `documents` that a description must never print: ids, names, fields,
  modules, sources, capabilities, roles, types, operations, `actor_is` and `at`, and every key.
  A string counts when it holds `_`, `.` or `:`, or a capital after its first character, and is
  not also a label or other prose of the documents.
  """
  def code_names(documents) do
    prose = MapSet.new(strings(documents, :prose))

    documents
    |> strings(:code)
    |> Enum.uniq()
    |> Enum.filter(&(String.length(&1) >= 3 and Regex.match?(~r/[_.:]|^.+\p{Lu}/u, &1)))
    |> Enum.reject(&MapSet.member?(prose, &1))
  end

  defp strings(map, which) when is_map(map) do
    Enum.flat_map(map, fn {key, value} ->
      keys = if which == :code, do: [key], else: []

      cond do
        key in @prose and is_binary(value) -> if(which == :prose, do: [value], else: [])
        is_binary(value) -> if(which == :code, do: [value], else: [])
        true -> strings(value, which)
      end ++ keys
    end)
  end

  defp strings(list, which) when is_list(list), do: Enum.flat_map(list, &strings(&1, which))
  defp strings(_other, _which), do: []

  # ---- builders -----------------------------------------------------------------------------------

  defp contract(name, context, description, nodes, relations, scenarios) do
    doc = %{
      "schema" => @schema,
      "kind" => "contract",
      "contract" => name,
      "module" => "Workshop.Contracts." <> Macro.camelize(String.replace(name, "workshop.", "")),
      "domain" => @domain,
      "context" => context,
      "version" => "v-" <> name,
      "digest" => "d-" <> name,
      "nodes" => complete("contract_document", "nodes", nodes),
      "relations" => complete("contract_document", "relations", relations),
      "scenarios" =>
        Map.merge(
          %{"unit" => [], "record" => [], "policy" => [], "process_manager" => [], "query" => []},
          scenarios
        )
    }

    if description, do: Map.put(doc, "description", description), else: doc
  end

  defp node(id, label, extra \\ %{}),
    do: Map.merge(%{"id" => id, "name" => name(id), "label" => label, "source" => @source}, extra)

  defp rel(type, from, to, extra \\ %{}) do
    tail = extra |> Enum.sort() |> Enum.map_join("", fn {_key, value} -> ":#{value}" end)
    Map.merge(%{"id" => "#{type}:#{from}:#{to}#{tail}", "from" => from, "to" => to}, extra)
  end

  defp unit(id, label) do
    node(id, label, %{
      "unit_kind" => "aggregate",
      "identity" => [field("#{name(id)}_id")],
      "state" => [field("status")]
    })
  end

  defp command(id, label, unit, extra \\ %{}),
    do:
      node(
        id,
        label,
        Map.merge(
          %{
            "unit" => unit,
            "fields" => [field("job_id")],
            "capability" => "workshop.#{name(id)}"
          },
          extra
        )
      )

  defp event(id, label, unit, extra \\ %{}) do
    node(
      id,
      label,
      Map.merge(
        %{
          "unit" => unit,
          "fields" => [field("job_id")],
          "type" => String.replace(String.replace(id, "event:", ""), ":", ".")
        },
        extra
      )
    )
  end

  defp actor(id, label, kind),
    do: node(id, label, %{"actor_kind" => kind, "role" => "workshop.#{name(id)}"})

  defp domain_actor(id, label, kind, opts \\ []) do
    node(id, label, %{
      "actor_kind" => kind,
      "role" => "workshop.#{name(id)}",
      "capabilities" => [],
      "responsibilities" => Keyword.get(opts, :responsibilities, [])
    })
  end

  defp contract_node(name, context) do
    node("contract:" <> name, nil, %{
      "context" => context,
      "module" => "Workshop.Contracts." <> Macro.camelize(String.replace(name, "workshop.", ""))
    })
  end

  defp payments do
    node(@payments, "Card payments", %{
      "direction" => "outbound",
      "unavailable_looks_like" => "a card cannot be charged",
      "expected_latency" => %{"amount" => 2, "unit" => "second"},
      "operations" => [
        %{"name" => "charge_card", "label" => "Charge a card", "source" => @source},
        %{"name" => "refund_card", "label" => nil, "source" => @source}
      ]
    })
  end

  defp term(text, definition, opts \\ []) do
    %{
      "text" => text,
      "definition" => definition,
      "source" => @source,
      "avoid" => Keyword.get(opts, :avoid, []),
      "translations" => Keyword.get(opts, :translations, [])
    }
  end

  defp field(name), do: %{"name" => name, "label" => nil, "type" => "string", "required" => true}

  defp unit_scenario(description, unit, command) do
    %{
      "id" => "scenario:#{description}",
      "description" => description,
      "target" => unit,
      "covers" => [],
      "given" => [],
      "command" => %{
        "command" => command,
        "data" => %{"job_id" => "job-1", "customer_id" => "cust-1"}
      },
      "expect" => %{}
    }
  end

  defp name(id), do: id |> String.split(":") |> List.last()

  # Every group the schema names for a document's section, empty unless given: an engine writes
  # them all.
  defp complete(document, section, groups) do
    schema = EhosContract.GraphRenderer.schema_path() |> File.read!() |> JSON.decode!()
    kinds = Map.keys(schema["$defs"][document]["properties"][section]["properties"])
    Map.merge(Map.new(kinds, &{&1, []}), groups)
  end
end
