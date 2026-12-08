defmodule PkgHiveDashboard.IdentityTest do
  use ExUnit.Case, async: false
  alias PkgHiveDashboard.Identity

  # The same bytes the node's Python tests check (made with `openssl pkeyutl -sign -rawin`).
  @seed Base.decode16!("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", case: :lower)
  @pub "03a107bff3ce10be1d70dd18e74bc09967e4d6309ba50d5f1ddc8664125531b8"
  @sig "e12fe569cae48fa2fe926abea676a4260a3b4dd415883cf2e0ab3e4a9a9441befe1ac40a10d8c8e040ff66240b885d64" <>
         "1b70bbf2be10cb95fd46533a5ac07e0b"
  @nonce "00112233445566778899aabbccddeeff"

  setup do
    dir = Path.join(System.tmp_dir!(), "pkghive-id-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    old = Application.get_env(:pkghive_dashboard, :identity_path)
    on_exit(fn ->
      Application.put_env(:pkghive_dashboard, :identity_path, old)
      File.rm_rf(dir)
    end)

    {:ok, dir: dir}
  end

  test "signs exactly what the node verifies", %{dir: dir} do
    path = Path.join(dir, "key")
    File.write!(path, Base.encode16(@seed, case: :lower))
    Application.put_env(:pkghive_dashboard, :identity_path, path)

    assert Identity.public_hex() == @pub

    headers = Identity.sign_headers("POST", "/control/prune", ~s({"a":1}), 1_796_700_000, @nonce)
    map = Map.new(headers, fn {k, v} -> {List.to_string(k), List.to_string(v)} end)
    assert map["x-pkghive-key"] == @pub
    assert map["x-pkghive-time"] == "1796700000"
    assert map["x-pkghive-nonce"] == @nonce
    assert map["x-pkghive-signature"] == @sig
  end

  test "makes a private key on first use and keeps it", %{dir: dir} do
    path = Path.join([dir, "sub", "key"])
    Application.put_env(:pkghive_dashboard, :identity_path, path)

    pub = Identity.public_hex()
    assert byte_size(pub) == 64 and pub =~ ~r/^[0-9a-f]{64}$/
    assert File.stat!(path).mode |> Bitwise.band(0o777) == 0o600

    :persistent_term.erase({Identity, path})
    assert Identity.public_hex() == pub
    assert Identity.fingerprint() =~ ~r/^SHA256:[A-Za-z0-9+\/]{43}$/
  end
end
