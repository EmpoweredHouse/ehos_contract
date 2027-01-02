defmodule EhosContract.Auth.VerifyTest do
  @moduledoc """
  EA: what `EhosContract.Auth.verify/2` accepts, and each reason it refuses with. Every refusal
  has a control beside it that differs in the one thing refused.
  """

  use EhosContract.Auth.KeyCase, async: false

  alias EhosContract.{Actor, Auth, Clock}

  setup do
    pair = key_pair()
    ehos = ehos({:keys, [pair]})
    %{pair: pair, ehos: ehos, keys: start_keys(ehos)}
  end

  test "a credential EHOS signed becomes the actor it describes", %{pair: pair, keys: keys} do
    scp = %{"clinic.open_visits_for_clinic" => %{"clinic_id" => ["north"]}}

    token =
      credential(pair, %{
        "sub" => "u-anna",
        "cap" => ["clinic.open_visits_for_clinic", "clinic.record_payment"],
        "scp" => scp
      })

    assert {:ok, %Actor{kind: :credential} = actor} = Auth.verify(token, keys: keys)
    assert actor.subject == "u-anna"

    assert actor.capabilities ==
             MapSet.new(["clinic.open_visits_for_clinic", "clinic.record_payment"])

    assert actor.scopes == scp
  end

  test "a credential without scp carries no scopes", %{pair: pair, keys: keys} do
    assert {:ok, %Actor{scopes: scopes}} = Auth.verify(credential(pair), keys: keys)
    assert scopes == %{}
  end

  describe "the algorithm is the header's Ed25519 and nothing else" do
    # Two layers refuse this: the header check in `verify/2`, and Joken, which does
    # not verify an `EdDSA` token with an `Ed25519` signer. Removing either leaves
    # the test green (checked 27 September 2026); it pins the outcome, not a layer.
    test "alg EdDSA is refused, though the key and the signature are the same kind",
         %{pair: pair, keys: keys} do
      token = credential(pair, %{}, header: %{"alg" => "EdDSA"})
      assert Auth.verify(token, keys: keys) == {:error, :bad_signature}
    end

    test "a header without kid is refused", %{pair: pair, keys: keys} do
      [header, payload, signature] = String.split(credential(pair), ".")
      header = header |> Base.url_decode64!(padding: false) |> Jason.decode!()
      header = header |> Map.delete("kid") |> Jason.encode!() |> Base.url_encode64(padding: false)

      assert Auth.verify(Enum.join([header, payload, signature], "."), keys: keys) ==
               {:error, :bad_signature}
    end

    test "a header naming critical parameters is refused", %{pair: pair, keys: keys} do
      token = credential(pair, %{}, header: %{"crit" => ["exp"]})
      assert Auth.verify(token, keys: keys) == {:error, :bad_signature}
    end

    test "something that is not a JWT is refused", %{keys: keys} do
      assert Auth.verify("not-a-credential", keys: keys) == {:error, :bad_signature}
      assert Auth.verify("", keys: keys) == {:error, :bad_signature}
    end
  end

  describe "the signature" do
    test "a credential signed by another key under a known kid is refused",
         %{pair: pair, keys: keys} do
      forger = key_pair()
      token = credential(%{forger | kid: pair.kid})
      assert Auth.verify(token, keys: keys) == {:error, :bad_signature}
    end

    test "a claim changed after signing is refused", %{pair: pair, keys: keys} do
      [header, _payload, signature] = String.split(credential(pair), ".")

      widened =
        credential(pair, %{"cap" => ["clinic.record_payment", "clinic.close_visit"]})
        |> String.split(".")
        |> Enum.at(1)

      assert Auth.verify(Enum.join([header, widened, signature], "."), keys: keys) ==
               {:error, :bad_signature}
    end

    test "a key no set in force holds is unknown", %{keys: keys} do
      assert Auth.verify(credential(key_pair()), keys: keys) == {:error, :unknown_key}
    end
  end

  describe "the claims" do
    test "another issuer is refused", %{pair: pair, keys: keys} do
      token = credential(pair, %{"iss" => "https://elsewhere.test"})
      assert Auth.verify(token, keys: keys) == {:error, :wrong_issuer}
      assert {:ok, _} = Auth.verify(token, keys: keys, issuer: "https://elsewhere.test")
    end

    test "another audience is refused, and so is the right one in a list",
         %{pair: pair, keys: keys} do
      assert Auth.verify(credential(pair, %{"aud" => "clinic/production"}), keys: keys) ==
               {:error, :wrong_audience}

      assert Auth.verify(credential(pair, %{"aud" => ["clinic/test"]}), keys: keys) ==
               {:error, :wrong_audience}

      assert Auth.verify(credential(pair, %{"aud" => "ehos"}), keys: keys) ==
               {:error, :wrong_audience}

      assert {:ok, _} =
               Auth.verify(credential(pair, %{"aud" => "clinic/production"}),
                 keys: keys,
                 audience: "clinic/production"
               )
    end

    test "a credential past its exp is expired, by the engine's clock", %{pair: pair, keys: keys} do
      exp = ~U[2026-09-27 10:10:00.000000Z]
      token = credential(pair, %{"exp" => DateTime.to_unix(exp)})

      assert {:ok, _} = Clock.at(DateTime.add(exp, -1), fn -> Auth.verify(token, keys: keys) end)
      assert Clock.at(exp, fn -> Auth.verify(token, keys: keys) end) == {:error, :expired}
    end

    test "a credential that claims to live longer than EHOS issues is refused",
         %{pair: pair, keys: keys} do
      now = ~U[2026-09-27 10:00:00.000000Z]
      exp = fn seconds -> credential(pair, %{"exp" => DateTime.to_unix(now) + seconds}) end

      Clock.at(now, fn ->
        assert {:ok, _} = Auth.verify(exp.(15 * 60), keys: keys)
        assert Auth.verify(exp.(15 * 60 + 1), keys: keys) == {:error, :bad_signature}
        assert Auth.verify(exp.(365 * 24 * 3600), keys: keys) == {:error, :bad_signature}
      end)
    end

    test "a credential without exp is expired", %{pair: pair, keys: keys} do
      token = credential(pair, %{"exp" => nil})
      assert Auth.verify(token, keys: keys) == {:error, :expired}
    end

    test "a credential whose claims have not the shape EHOS writes is refused",
         %{pair: pair, keys: keys} do
      assert Auth.verify(credential(pair, %{"sub" => 81}), keys: keys) == {:error, :bad_signature}

      # An empty subject would label every such actor `actor:`, one actor for all of
      # them, sharing its idempotency keys and so its receipts.
      assert Auth.verify(credential(pair, %{"sub" => ""}), keys: keys) == {:error, :bad_signature}

      assert Auth.verify(credential(pair, %{"sub" => " "}), keys: keys) ==
               {:error, :bad_signature}

      # JSON's "\u0000" decodes to a NUL, which no text column holds: a subject is the actor's
      # name in every row, so one with a NUL would make every request a 500 (#66).
      assert Auth.verify(credential(pair, %{"sub" => "u-anna" <> <<0>>}), keys: keys) ==
               {:error, :bad_signature}

      # A subject is held to 255 bytes, as client_id is; past about 2.7 KB it would fail
      # the insert of the decision row it names (#771).
      long = String.duplicate("u", 256)

      assert Auth.verify(credential(pair, %{"sub" => long}), keys: keys) ==
               {:error, :bad_signature}

      longest = String.duplicate("u", 255)

      assert {:ok, %{subject: ^longest}} =
               Auth.verify(credential(pair, %{"sub" => longest}), keys: keys)

      assert Auth.verify(credential(pair, %{"cap" => "all"}), keys: keys) ==
               {:error, :bad_signature}

      assert Auth.verify(credential(pair, %{"scp" => %{"clinic.x" => "north"}}), keys: keys) ==
               {:error, :bad_signature}
    end
  end

  describe "the tokens sign-in brings" do
    # An ID token is signed with the credentials' key and, for an application's own
    # client, carries its audience: only the missing `cap` tells it from a credential.
    # EHOS's sign-in makes that refusal a security property, so it is pinned here (S9 in
    # docs/adr/browser-session.md).
    test "an ID token presented as a bearer credential is refused", %{pair: pair, keys: keys} do
      claims = %{
        "aud" => "clinic/test",
        "auth_time" => DateTime.to_unix(DateTime.utc_now()) - 60,
        "sid" => "s-81",
        "nonce" => "n-81"
      }

      id_token = credential(pair, claims, drop: ["cap", "jti"])
      assert Auth.verify(id_token, keys: keys) == {:error, :bad_signature}

      # Control: the same claims with a `cap` are a credential.
      with_cap = credential(pair, claims, drop: ["jti"])
      assert {:ok, _} = Auth.verify(with_cap, keys: keys)
    end

    # RFC 9068 §2.2: a credential issued through sign-in names the client it was
    # issued to, and the actor keeps it, for the log to record (#768).
    test "a credential that names its client_id gives an actor with that client",
         %{pair: pair, keys: keys} do
      token = credential(pair, %{"client_id" => "clinic-pages/test"})

      assert {:ok, %Actor{subject: "u-anna"} = actor} = Auth.verify(token, keys: keys)
      assert actor.capabilities == MapSet.new(["clinic.record_payment"])
      assert {actor.client_id, actor.act} == {"clinic-pages/test", nil}
    end
  end

  describe "the client and who acts (#768)" do
    test "a credential naming a client and who acts for its subject gives an actor with both",
         %{pair: pair, keys: keys} do
      act = %{"sub" => "assistant-3", "client_id" => "assistant"}
      token = credential(pair, %{"client_id" => "assistant", "act" => act})

      assert {:ok, %Actor{subject: "u-anna"} = actor} = Auth.verify(token, keys: keys)
      assert {actor.client_id, actor.act} == {"assistant", act}
      assert Actor.label(actor) == "actor:u-anna"
    end

    test "a credential without client_id is accepted, and its actor names no client",
         %{pair: pair, keys: keys} do
      assert {:ok, %Actor{client_id: nil, act: nil}} = Auth.verify(credential(pair), keys: keys)
    end

    test "a client_id or an act of another shape is refused", %{pair: pair, keys: keys} do
      for claims <- [
            %{"client_id" => ""},
            %{"client_id" => 7},
            %{"client_id" => "assistant\u0000"},
            %{"act" => "assistant-3"},
            %{"act" => %{"client_id" => "assistant"}},
            %{"act" => %{"sub" => ""}},
            %{
              "act" => %{
                "sub" => "a",
                "act" => %{
                  "sub" => "b",
                  "act" => %{"sub" => "c", "act" => %{"sub" => "d", "act" => %{"sub" => "e"}}}
                }
              }
            }
          ] do
        assert Auth.verify(credential(pair, claims), keys: keys) == {:error, :bad_signature},
               inspect(claims)
      end
    end
  end

  describe "EHOS's reader, the recipient (#808)" do
    @export %{
      "ehos_subject_kind" => "recipient",
      "sub" => "recipient-1",
      "cap" => ["ehos_export"],
      "scp" => %{"ehos_export" => %{"view" => ["clinic_payments"]}},
      "client_id" => "recipient:0c4f3e4a-7b1d-4c55-9a3e-1f0f5b9b2d11",
      "act" => %{"sub" => "ei"}
    }

    test "holds the export alone, scoped to its views", %{pair: pair, keys: keys} do
      assert {:ok, %Actor{} = actor} = Auth.verify(credential(pair, @export), keys: keys)
      assert actor.subject == "recipient-1"
      assert actor.capabilities == MapSet.new(["ehos_export"])
      assert actor.scopes == %{"ehos_export" => %{"view" => ["clinic_payments"]}}
      assert actor.client_id == "recipient:0c4f3e4a-7b1d-4c55-9a3e-1f0f5b9b2d11"
      assert actor.act == %{"sub" => "ei"}
    end

    test "a recipient in any other form is refused", %{pair: pair, keys: keys} do
      for claims <- [
            %{"cap" => []},
            %{"cap" => ["ehos_export", "clinic.record_payment"]},
            %{"cap" => ["clinic.record_payment"]},
            %{"scp" => %{}},
            %{"scp" => %{"ehos_export" => %{"view" => []}}},
            %{"scp" => %{"ehos_export" => %{"view" => [""]}}},
            %{"scp" => %{"ehos_export" => %{"view" => ["a"], "kind" => ["rows"]}}},
            %{"scp" => %{"ehos_export" => %{"table" => ["a"]}}},
            %{"scp" => %{"ehos_export" => %{"view" => ["a"]}, "clinic.x" => %{"id" => ["1"]}}}
          ] do
        token = credential(pair, Map.merge(@export, claims))
        assert Auth.verify(token, keys: keys) == {:error, :bad_recipient}, inspect(claims)
      end

      token = credential(pair, @export, drop: ["scp"])
      assert Auth.verify(token, keys: keys) == {:error, :bad_recipient}

      # A claim of another shape is refused before, as for every credential.
      claims = Map.put(@export, "scp", %{"ehos_export" => %{"view" => [7]}})
      assert Auth.verify(credential(pair, claims), keys: keys) == {:error, :bad_signature}
    end

    test "nobody else holds the export", %{pair: pair, keys: keys} do
      for kind <- [nil, "person", "workload", "Recipient"] do
        claims = Map.put(@export, "ehos_subject_kind", kind)
        assert Auth.verify(credential(pair, claims), keys: keys) == {:error, :bad_recipient}

        claims = Map.merge(claims, %{"cap" => ["clinic.record_payment", "ehos_export"]})
        assert Auth.verify(credential(pair, claims), keys: keys) == {:error, :bad_recipient}
      end

      token = credential(pair, @export, drop: ["ehos_subject_kind"])
      assert Auth.verify(token, keys: keys) == {:error, :bad_recipient}
    end

    test "control: a person's credential that names a subject kind is a person's",
         %{pair: pair, keys: keys} do
      claims = %{"ehos_subject_kind" => "person", "cap" => ["clinic.record_payment"]}
      assert {:ok, %Actor{}} = Auth.verify(credential(pair, claims), keys: keys)
    end

    test "the refusal comes after the signature and the claims every credential has",
         %{pair: pair, keys: keys} do
      expired = Map.merge(@export, %{"cap" => [], "exp" => DateTime.to_unix(Clock.now()) - 1})
      assert Auth.verify(credential(pair, expired), keys: keys) == {:error, :expired}
    end
  end

  test "a credential signed by the previous key verifies while the JWKS publishes both",
       %{pair: previous, ehos: ehos, keys: keys} do
    current = key_pair()
    answer(ehos, {:keys, [current, previous]})
    :ok = EhosContract.Auth.Keys.refresh(keys)

    assert {:ok, _} = Auth.verify(credential(previous), keys: keys)
    assert {:ok, _} = Auth.verify(credential(current), keys: keys)
  end
end
