defmodule FormRig.Period do
  @moduledoc "**Invented.** The check of `FormRig.Domain`'s value `:period`."

  use FormRig.Domain, value: :period

  @impl true
  def written_as_month(period), do: period =~ ~r/\A[0-9]{4}-(0[1-9]|1[0-2])\z/
end

defmodule FormRig.Line do
  @moduledoc "**Invented.** The check of `FormRig.Domain`'s value `:line`."

  use FormRig.Domain, value: :line

  @impl true
  def counted(%{quantity: quantity}), do: quantity >= 1
end

defmodule FormRig.InvoiceDecider do
  @moduledoc """
  **Invented.** The decider of `FormRig.Invoicing`'s invoice: it issues what it is asked,
  once, and not when it falls due before its period is over.
  """

  use FormRig.Invoicing, aggregate: :invoice

  @impl true
  def issue_invoice(%IssueInvoice{}, %State{issued: true}), do: reject(:issued_once)

  def issue_invoice(%IssueInvoice{} = c, _state) do
    if Date.compare(c.due_on, period_end(c.period)) != :gt,
      do: reject(:due_after_period),
      else:
        emit(%InvoiceIssued{
          invoice_id: c.invoice_id,
          period: c.period,
          amount: c.amount,
          lines: c.lines,
          method: c.method,
          due_on: c.due_on,
          paid: c.paid,
          sent_at: c.sent_at,
          note: c.note,
          items: c.items,
          billing_address: c.billing_address
        })
  end

  @impl true
  def evolve(state, %InvoiceIssued{}), do: %{state | issued: true}

  defp period_end(period) do
    [year, month] = period |> String.split("-") |> Enum.map(&String.to_integer/1)
    Date.new!(year, month, 1) |> Date.end_of_month()
  end
end
