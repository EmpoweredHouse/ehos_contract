defmodule EhosContract.BoundedValuesTest do
  @moduledoc """
  Values a request controls are bounded where what holds them is: a decimal finite and
  of a size its log form can be written in, an identifier no longer than an index entry
  can key, an integer within a 64-bit column, a date within the years Postgres keeps.
  Past a bound a value does not fit its type, `{field, :type}`, rather than failing a
  write or a host's read model later. Reading the log back asks none of it: what was
  written before the bounds still reads.
  """

  use EhosContract.DataCase, async: false

  import Plug.Conn
  import Plug.Test

  alias EhosContract.{Actor, Codec}

  @opts EhosContract.Plug.init(contracts: [DispatchRig.Ledger, DispatchRig.Transfer])
  @clerk Actor.credential("u-1", ["dispatch_rig.open_account", "dispatch_rig.deposit"])

  defp field(type), do: [%{name: :value, type: type, optional: false}]
  defp decoded(type, value), do: Codec.decode(field(type), %{"value" => value}, %{})

  defp http(path, body) do
    conn(:post, path, Jason.encode!(body))
    |> put_req_header("content-type", "application/json")
    |> put_req_header("idempotency-key", "req-#{System.unique_integer([:positive])}")
    |> assign(:ehos_contract_actor, @clerk)
    |> EhosContract.Plug.call(@opts)
  end

  describe "a decimal" do
    test "is finite, with an exponent and a coefficient of at most a thousand digits" do
      for value <- [
            "NaN",
            "Infinity",
            "-Infinity",
            "1E1001",
            "1E-1001",
            String.duplicate("9", 1001)
          ] do
        assert decoded(:decimal, value) == {:error, [value: :type]}, value
      end

      # Decimal itself parses text within decimal128: at most 34 digits, an exponent to 6144.
      for value <- ["1E1000", "1E-1000", String.duplicate("9", 34), "12.50", 7] do
        assert {:ok, %{value: %Decimal{}}} = decoded(:decimal, value), inspect(value)
      end
    end

    # A struct a host's code built would otherwise fail at the append, where `:normal`
    # refuses to write past its digits.
    test "a struct past the bounds is a problem, not an exception at the write" do
      assert Codec.problems(field(:decimal), %{value: Decimal.new(1, 1, 50_000)}, %{}) ==
               [value: :type]

      assert Codec.problems(
               field(:decimal),
               %{value: Decimal.new(1, Integer.pow(10, 1000), 0)},
               %{}
             ) ==
               [value: :type]

      assert Codec.problems(field(:decimal), %{value: Decimal.new("NaN")}, %{}) == [value: :type]
      assert Codec.problems(field(:decimal), %{value: Decimal.new("12.50")}, %{}) == []
    end
  end

  describe "an identifier" do
    test "is at most 255 bytes, over HTTP and from code" do
      long = String.duplicate("a", 256)

      conn = http("/commands/dispatch_rig.open_account", %{account_id: long, branch_id: "b-7"})

      assert {conn.status, Jason.decode!(conn.resp_body)} ==
               {422, %{"invalid" => %{"account_id" => "type"}}}

      assert Codec.problems(field(:id), %{value: long}, %{}) == [value: :type]

      assert decoded(:id, long) == {:error, [value: :type]}

      # Empty, decoding refuses it as `problems/4` does: an inbox takes a published event by
      # decoding alone. The log read back still opens it.
      assert decoded(:id, "") == {:error, [value: :type]}
      assert Codec.problems(field(:id), %{value: ""}, %{}) == [value: :type]
      open = fn _path, _subject, value -> {:ok, value} end
      assert {:ok, %{value: ""}} = Codec.decode(field(:id), %{"value" => ""}, %{}, open: open)

      # And a query's parameter.
      auditor = Actor.credential("u-2", ["dispatch_rig.balance_of"])

      query =
        conn(:get, "/queries/dispatch_rig.balance_of?account_id=#{long}")
        |> assign(:ehos_contract_actor, auditor)
        |> EhosContract.Plug.call(@opts)

      assert {query.status, Jason.decode!(query.resp_body)} ==
               {422, %{"invalid" => %{"account_id" => "type"}}}

      ok =
        http("/commands/dispatch_rig.open_account", %{
          account_id: String.duplicate("a", 255),
          branch_id: "b-7"
        })

      assert ok.status == 200
    end
  end

  describe "an integer" do
    test "is within a signed 64-bit integer" do
      {:ok, _} =
        EhosContract.call(
          {:command, "dispatch_rig.open_account"},
          %{"account_id" => "a-1", "branch_id" => "b-7"},
          actor: @clerk
        )

      conn = http("/commands/dispatch_rig.deposit", %{account_id: "a-1", amount: 2 ** 63})

      assert {conn.status, Jason.decode!(conn.resp_body)} ==
               {422, %{"invalid" => %{"amount" => "type"}}}

      assert decoded(:integer, -(2 ** 63) - 1) == {:error, [value: :type]}
      assert {:ok, %{value: 9_223_372_036_854_775_807}} = decoded(:integer, 2 ** 63 - 1)
      assert Codec.problems(field(:integer), %{value: 2 ** 70}, %{}) == [value: :type]
    end
  end

  describe "a date and a timestamp" do
    test "are within the years 1 to 9999" do
      for {type, value} <- [
            {:date, "0000-12-31"},
            {:date, "-0001-01-01"},
            {:timestamp, "0000-01-01T00:00:00Z"}
          ] do
        assert decoded(type, value) == {:error, [value: :type]}, value
      end

      assert {:ok, _} = decoded(:date, "0001-01-01")
      assert {:ok, _} = decoded(:date, "9999-12-31")
      assert {:ok, _} = decoded(:timestamp, "9999-12-31T23:59:59Z")
      assert Codec.problems(field(:date), %{value: ~D[0000-01-01]}, %{}) == [value: :type]
    end
  end

  test "a decimal within the bounds reads back from the log, past what Decimal parses" do
    # Decimal 3.2.0 parses text only within decimal128, 34 digits, and 3.2.1 folds every
    # trailing zero past the exponent's bound; the log writes a value in its plain form,
    # which within the bounds can run to two thousand characters.
    open = fn _path, _subject, value -> {:ok, value} end

    for decimal <- [
          Decimal.new(1, 10 ** 34, 0),
          Decimal.new(-1, 10 ** 999 + 7, -3),
          Decimal.new(1, 9, 1000),
          Decimal.new(1, 10 ** 999, -1000),
          Decimal.new(1, 100, 999),
          Decimal.new(-1, 10 ** 999, 1000)
        ] do
      [stored] = Codec.encode(field(:decimal), %{value: decimal}, %{}) |> Map.values()

      assert {:ok, %{value: read}} =
               Codec.decode(field(:decimal), %{"value" => stored}, %{}, open: open)

      assert Decimal.equal?(read, decimal)
      assert {:ok, %{value: input}} = decoded(:decimal, stored)
      assert Decimal.equal?(input, decimal)
    end

    # The engine reads plain digits past 34 significant ones itself, so the value it builds
    # is the same with every Decimal 3: the log's own text, or the same digits padded with
    # leading zeros, reads as one struct.
    long = "1" <> String.duplicate("0", 1999)
    assert decoded(:decimal, long) == {:ok, %{value: Decimal.new(1, 10 ** 999, 1000)}}
    assert decoded(:decimal, "-" <> long) == {:ok, %{value: Decimal.new(-1, 10 ** 999, 1000)}}

    padded = String.duplicate("0", 31) <> "1000"
    assert decoded(:decimal, padded) == decoded(:decimal, "1000")
    assert decoded(:decimal, padded) == {:ok, %{value: Decimal.new(1, 1000, 0)}}

    # A JSON number past 34 digits is held to the bounds as its text is.
    assert {:ok, %{value: number}} = decoded(:decimal, 10 ** 40)
    assert Decimal.equal?(number, Decimal.new(1, 10 ** 40, 0))

    # Past the bounds, as text, it stays refused.
    assert decoded(:decimal, String.duplicate("1", 1001)) == {:error, [value: :type]}
    assert decoded(:decimal, String.duplicate("1", 2003)) == {:error, [value: :type]}
    assert decoded(:decimal, "1.5x") == {:error, [value: :type]}

    # Bytes a direct caller passed, not UTF-8, are refused rather than raised on.
    assert decoded(:decimal, <<"12", 255>>) == {:error, [value: :type]}
  end

  test "reading the log back asks none of it" do
    open = fn _path, _subject, value -> {:ok, value} end

    fields = [
      %{name: :value, type: :integer, optional: false},
      %{name: :id, type: :id, optional: false}
    ]

    stored = %{"value" => 2 ** 70, "id" => String.duplicate("a", 300)}

    assert {:ok, %{value: value}} = Codec.decode(fields, stored, %{}, open: open)
    assert value == 2 ** 70

    for {type, raw} <- [
          {:decimal, "NaN"},
          {:date, "0000-01-01"},
          {:timestamp, "0000-01-01T00:00:00Z"}
        ] do
      assert {:ok, _} = Codec.decode(field(type), %{"value" => raw}, %{}, open: open), raw
      assert decoded(type, raw) == {:error, [value: :type]}, raw
    end
  end

  test "over HTTP, a query string that is not UTF-8 is a 400, after the caller may ask" do
    auditor = Actor.credential("u-2", ["dispatch_rig.balance_of"])

    conn =
      conn(:get, "/queries/dispatch_rig.balance_of?account_id=%FF")
      |> assign(:ehos_contract_actor, auditor)
      |> EhosContract.Plug.call(@opts)

    assert {conn.status, Jason.decode!(conn.resp_body)} ==
             {400, %{"error" => "invalid_query_string"}}

    stranger =
      conn(:get, "/queries/dispatch_rig.balance_of?account_id=%FF")
      |> assign(:ehos_contract_actor, Actor.credential("u-3", []))
      |> EhosContract.Plug.call(@opts)

    assert stranger.status == 403

    # Past Plug's length a query string is 414, as Plug says, not a 400.
    long =
      conn(
        :get,
        "/queries/dispatch_rig.balance_of?account_id=" <> String.duplicate("a", 1_000_001)
      )
      |> assign(:ehos_contract_actor, auditor)
      |> EhosContract.Plug.call(@opts)

    assert {long.status, Jason.decode!(long.resp_body)} ==
             {414, %{"error" => "invalid_query_string"}}
  end

  # Both limits are Plug's, from the versions the package requires: nesting since the fix
  # of CVE-2026-54892, the count of parameters since 1.20.5. Each is held on both sides, so
  # a Plug that lowers one fails here rather than in a host.
  test "over HTTP, a query string nested too deep or with too many parameters is a 400" do
    auditor = Actor.credential("u-2", ["dispatch_rig.balance_of"])

    answer = fn query ->
      conn =
        conn(:get, "/queries/dispatch_rig.balance_of?" <> query)
        |> assign(:ehos_contract_actor, auditor)
        |> EhosContract.Plug.call(@opts)

      {conn.status, Jason.decode!(conn.resp_body)}
    end

    unreadable = {400, %{"error" => "invalid_query_string"}}
    nested = &("account_id" <> String.duplicate("[a]", &1) <> "=1")
    params = &("account_id=a-1&" <> Enum.map_join(1..&1, "&", fn n -> "p#{n}=1" end))

    assert answer.(nested.(32)) == unreadable
    assert answer.(params.(10_000)) == unreadable
    refute answer.(nested.(31)) == unreadable
    refute answer.(params.(9_999)) == unreadable
  end
end
