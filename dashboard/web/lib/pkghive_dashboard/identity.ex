defmodule PkgHiveDashboard.Identity do
  @moduledoc """
  This dashboard's own ed25519 key. Its public half (64 hex characters) is how a core node knows
  which dashboard is calling; the private half never leaves this machine.

  The key is made on first use and kept in a file only the dashboard's user can read. The path comes from
  `config :pkghive_dashboard, :identity_path`, which runtime.exs sets from PKGHIVE_DASHBOARD_KEY, else
  $STATE_DIRECTORY (set by systemd) or ~/.local/state/pkghive-dashboard.
  """

  @doc "The public key as 64 lowercase hex characters."
  def public_hex, do: key() |> elem(0) |> Base.encode16(case: :lower)

  @doc "Short, ssh-style fingerprint of the public key, for people to compare by eye."
  def fingerprint(pub_hex \\ nil) do
    raw = if pub_hex, do: Base.decode16!(pub_hex, case: :lower), else: elem(key(), 0)
    "SHA256:" <> (:crypto.hash(:sha256, raw) |> Base.encode64(padding: false))
  end

  @doc "A name for this dashboard that people see in the core's request list."
  def name do
    Application.get_env(:pkghive_dashboard, :dashboard_name) ||
      (case :inet.gethostname() do
         {:ok, host} -> "dashboard on " <> List.to_string(host)
         _ -> "dashboard"
       end)
  end

  @doc """
  The headers that prove a request comes from this dashboard. The signed text is
  `pkghive-v1 / METHOD / path / timestamp / nonce / sha256(body)`; the node rebuilds it byte for byte.
  """
  def sign_headers(method, path, body, now \\ System.os_time(:second), nonce \\ nil) do
    nonce = nonce || (:crypto.strong_rand_bytes(16) |> Base.encode16(case: :lower))
    {pub, priv} = key()
    sig = :crypto.sign(:eddsa, :none, signing_message(method, path, now, nonce, body), [priv, :ed25519])

    [
      {~c"x-pkghive-key", Base.encode16(pub, case: :lower) |> String.to_charlist()},
      {~c"x-pkghive-time", Integer.to_string(now) |> String.to_charlist()},
      {~c"x-pkghive-nonce", String.to_charlist(nonce)},
      {~c"x-pkghive-signature", Base.encode16(sig, case: :lower) |> String.to_charlist()}
    ]
  end

  @doc false
  def signing_message(method, path, timestamp, nonce, body) do
    Enum.join(
      ["pkghive-v1", String.upcase(method), path, Integer.to_string(timestamp), nonce,
       :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)],
      "\n"
    )
  end

  # ----- the key file -----

  defp key do
    case :persistent_term.get({__MODULE__, path()}, nil) do
      nil ->
        k = load_or_create(path())
        :persistent_term.put({__MODULE__, path()}, k)
        k

      k ->
        k
    end
  end

  def path do
    Application.get_env(:pkghive_dashboard, :identity_path) ||
      Path.join(System.get_env("STATE_DIRECTORY") || Path.expand("~/.local/state/pkghive-dashboard"), "dashboard-key")
  end

  defp load_or_create(path) do
    with {:ok, text} <- File.read(path),
         {:ok, seed} when byte_size(seed) == 32 <- Base.decode16(String.trim(text), case: :mixed) do
      derive(seed)
    else
      _ -> create(path)
    end
  end

  defp derive(seed) do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519, seed)
    {pub, priv}
  end

  defp create(path) do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    File.mkdir_p!(Path.dirname(path))
    # create the file empty and private first, so the secret is never readable by others
    File.write!(path, "")
    File.chmod!(path, 0o600)
    File.write!(path, Base.encode16(priv, case: :lower) <> "\n")
    {pub, priv}
  end
end
