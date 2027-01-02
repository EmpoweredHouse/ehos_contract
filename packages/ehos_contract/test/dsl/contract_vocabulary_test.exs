defmodule EhosContract.ContractVocabularyTest do
  @moduledoc """
  v2 plan, E4: **the contract DSL's vocabulary, pinned.** `vocabulary/0` is derived
  from the extension's entity definitions, not from a list kept beside them, so this
  literal is the one place a word is written down twice — on purpose. A word added
  or removed fails this test, and the change it records belongs in the commit that
  makes it.

  The shapes that repeat — a field, an event, a command, a unit's body — are named
  once below; the paths are every place the DSL lets them be written.

  > **Pinned anew 29 September 2026, E11d.** Until the cut this literal was the v2
  > vocabulary beside v1's, and the universality gate's "no word added for it" was
  > measured against v1's keys. v2 did not add to v1's vocabulary; it replaced it
  > wholesale by taking ESDM's, so a comparison with v1 no longer measures anything.
  > From here on the gate counts from this literal: a word added for one domain's
  > sake is a change here, in the commit that adds it, and has to say which domain
  > needed it.
  """

  use ExUnit.Case, async: true

  # Plan EL2: `issued_by`, the external that gives a value; plan T1: `supplied_by`, who
  # gives it instead of the caller. #808: `ei`, for no domain's sake: what of a read
  # model's row leaves for EHOS's reader. Every field takes it, since one entity declares
  # them all; only a read model's row field may say it (F11).
  @field [
    :name,
    :type,
    :optional,
    :label,
    :personal,
    :subject,
    :default,
    :issued_by,
    :supplied_by,
    :ei
  ]
  # Plan DD, P2h (#221): no `terminal:`, no stage group in a unit and no `process`: a
  # process is a module of its own.
  # #713: `description`, for no domain's sake: the assistant document carries it, and a
  # capability an assistant is offered needs more than its label.
  @event [:name, :label, :description, :depends_on, :recorded_by, :schema_version, :source]
  @command [:name, :label, :description, :by, :emits, :rejects, :creates, :scope, :reads] ++
             [:source]

  defp unit(kind) do
    %{
      [kind] => [:name, :label, :identity, :source],
      [kind, :state] => [],
      [kind, :state, :field] => @field,
      [kind, :invariant] => [:name, :label, :source],
      [kind, :command] => @command,
      [kind, :command, :field] => @field,
      # Plan EL2: ESDM's constraint, checked as an invariant is.
      [kind, :command, :constraint] => [:name, :label, :source],
      # Plan DD, A1 (#247): the person who must issue it.
      [kind, :command, :actor_is] => [:field, :or_rejects],
      [kind, :event] => @event,
      [kind, :event, :field] => @field,
      [kind, :event, :upcast] => [:from, :rename, :default, :function]
    }
  end

  test "the words did not change without this test changing with them" do
    expected =
      unit(:aggregate)
      # Plan EM3: a new aggregate's identity may be the library's to give.
      |> Map.put([:aggregate], [:name, :label, :identity, :generated, :source])
      # Plan LC1 (#99): an aggregate's lifecycle, and the statuses its command may be issued
      # in, with what it is refused on outside; a boundary has none of them.
      |> Map.merge(%{
        [:aggregate, :command] => @command ++ [:from, :or_rejects],
        [:aggregate, :lifecycle] => [],
        [:aggregate, :lifecycle, :status] => [:name, :label, :final, :source],
        [:aggregate, :lifecycle, :initial] => [:status, :on, :source],
        [:aggregate, :lifecycle, :transition] => [:from, :event, :to, :source]
      })
      |> Map.merge(unit(:dcb))
      |> Map.merge(%{
        [:dcb, :consults] => [:event, :match, :where],
        # Plan EP1: `source` on every declaration, the first rung of the ladder.
        [:policy] => [:name, :label, :handles, :issues, :delivery, :idempotency, :source],
        [:effect] => [:name, :label, :handles, :calls, :delivery, :idempotency, :source],
        [:process_manager] => [:name, :label, :correlate, :delivery, :idempotency, :source],
        [:process_manager, :state] => [],
        [:process_manager, :state, :field] => @field,
        [:process_manager, :starts_on] => [:event, :sets, :issues],
        [:process_manager, :on] => [:event, :issues, :sets, :cancels],
        [:process_manager, :timer] => [:name, :label, :wait, :at, :issues, :source],
        [:process_manager, :ends_on] => [:event],
        # Plan EP2: a reaction's rules, which a scenario illustrates.
        [:policy, :constraint] => [:name, :label, :source],
        [:effect, :constraint] => [:name, :label, :source],
        [:process_manager, :constraint] => [:name, :label, :source],
        [:process_manager, :invariant] => [:name, :label, :source],
        # #472: the table a read model's rows are kept in, and their key.
        # #808: whether EHOS's reader takes it, and as documents by which title and date.
        [:read_model] =>
          [:name, :label, :projects, :delivery, :table, :key, :ei, :title, :date] ++
            [:source],
        [:read_model, :field] => @field,
        [:query] => [:name, :label, :description, :reads, :by, :returns, :scope, :source],
        [:query, :param] => [:name, :type, :optional, :label],
        [:query, :constraint] => [:name, :label, :source],
        # Plan EM2: ESDM's domain service.
        [:domain_service] => [:name, :label, :source],
        [:domain_service, :function] => [:name, :label],
        [:domain_service, :function, :returns] => [:type, :optional],
        [:domain_service, :function, :argument] => [:name, :type, :optional, :label],
        [:domain_service, :function, :rule] => [:name, :label, :examples, :source],
        [:consumes] => [:from, :events, :as],
        [:consumes, :field] => @field,
        [:subscribe] => [:from, :as],
        [:subscribe, :field] => @field,
        [:publish] => [:name, :version, :as, :from, :fields, :idempotent_on],
        [:scenario] => [:description, :target, :actor, :as, :rejected, :illustrates, :ended],
        [:scenario, :given] => [:event, :data, :at],
        [:scenario, :given_entity] => [:entity, :data],
        [:scenario, :command] => [:name, :data],
        [:scenario, :on] => [:name, :data],
        [:scenario, :query] => [:name, :data],
        # Issue #430: an event an actor of its `recorded_by:` records.
        [:scenario, :record] => [:name, :data],
        [:scenario, :expect] => [:event, :data],
        [:scenario, :issues] => [:command, :data],
        [:scenario, :sets] => [:timer],
        [:scenario, :cancels] => [:timer],
        [:scenario, :answers] => [:rows],
        [:scenario, :state] => [:data]
      })

    assert EhosContract.Contract.vocabulary() == expected
  end

  test "public: is not a word: an event leaves the application only through publish (D11)" do
    refute :public in EhosContract.Contract.vocabulary()[[:aggregate, :event]]
  end
end
