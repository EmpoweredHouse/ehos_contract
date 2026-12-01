defmodule Billing.PagesTest do
  @moduledoc """
  The pages of `Billing`, from its compiled modules: the description its contract, a
  command and its process module declare stands under each one's title (#714).
  """

  use ExUnit.Case, async: true

  alias EhosContract.Pages

  test "the description of a contract, a command and a process module stands under each title" do
    modules = [Billing.Contracts.Subscriptions, Billing.Processes.Month]

    for opts <- [[], [audience: :owner]] do
      pages = Pages.render(Billing.Domain, modules, opts)

      for {path, description} <- [
            {"subscriptions/subscriptions/index.md",
             "A customer's subscription to a plan, the usage it records, and the invoice of each month."},
            {"subscriptions/subscriptions/commands/cancel_subscription.md",
             "Ends the subscription. No later month is closed or invoiced."},
            {"processes/month.md",
             "One month of a subscription, from its close to its payment or write-off."}
          ] do
        # The marker, the title and the row under it, each with a blank line after it.
        assert pages[path] |> String.split("\n") |> Enum.at(6) == description, path
      end
    end
  end
end
