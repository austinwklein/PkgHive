defmodule PkgHiveDashboard.Hive.Client do
  @moduledoc """
  JSON over HTTP(S) to PkgHive nodes, using Erlang's built-in :httpc.

  TLS: nodes use self-signed certificates. The core node (PKGHIVE_CORE_URL) is checked against the
  certificate you pinned with PKGHIVE_CORE_CERT, and only that node ever receives the control token.
  Other nodes are read over TLS without verification (read-only data, nothing secret is sent).
  """

  @callback get(base :: String.t(), path :: String.t()) :: {:ok, map()} | :error

  def get(base, path, timeout \\ 2500) do
    url = String.to_charlist(base <> path)

    case :httpc.request(:get, {url, []}, http_opts(base, timeout), body_format: :binary) do
      {:ok, {{_, 200, _}, _headers, body}} -> decode(body) |> ok_or_error()
      _ -> :error
    end
  end

  @doc """
  POST JSON with the control token to the core node. Returns {:ok, map} or {:error, message}.
  Refuses anything but the core node, and refuses to send the token over an unpinned connection.
  """
  def post(base, path, payload, timeout \\ 8000) do
    cfg = Application.get_env(:pkghive_dashboard, :hive, [])

    cond do
      base != cfg[:core_url] ->
        {:error, "Control actions only go to the core node."}

      not secure?(base, cfg) ->
        {:error, "Refusing to send credentials without TLS and a pinned certificate."}

      true ->
        json = Jason.encode!(payload)

        case auth_headers(base, path, json, cfg) do
          {:ok, headers} -> send_post(base, path, headers, json, timeout)
          {:error, _} = error -> error
        end
    end
  end

  @doc "Ask a core for access. The local control token rides along only for the core it belongs to."
  def request_access(base, key, name, timeout \\ 5000) do
    cfg = Application.get_env(:pkghive_dashboard, :hive, [])
    headers = if bearer?(base, cfg), do: [bearer(cfg)], else: []
    send_post(base, "/access/request", headers, Jason.encode!(%{key: key, name: name}), timeout)
  end

  @doc "What the core says about this dashboard key: \"approved\", \"pending\" or \"unknown\"."
  def access_state(base, key) do
    case get(base, "/access/state?key=" <> key, 4000) do
      {:ok, %{"state" => state}} when state in ["approved", "pending", "unknown"] -> {:ok, state}
      _ -> :error
    end
  end

  @doc """
  The certificate a node presents, without trusting it. Used once, to show its fingerprint so a person
  can confirm it before it is pinned. {:ok, der} | {:error, reason}.
  """
  def peek_cert("https://" <> rest) do
    {host, port} =
      case String.split(rest |> String.split("/") |> hd(), ":") do
        [h, p] -> {h, String.to_integer(p)}
        [h] -> {h, 443}
      end

    opts = [verify: :verify_none, server_name_indication: :disable, active: false]

    case :ssl.connect(String.to_charlist(host), port, opts, 4000) do
      {:ok, socket} ->
        result = :ssl.peercert(socket)
        :ssl.close(socket)
        result

      {:error, reason} ->
        {:error, reason}
    end
  end

  def peek_cert(_), do: {:error, :not_https}

  @doc "sha256 of a DER certificate, lowercase hex (what nodes advertise as `fp`)."
  def fingerprint(der), do: :crypto.hash(:sha256, der) |> Base.encode16(case: :lower)

  @doc "True when this dashboard may sign requests for `base` (the core approved its key)."
  def signing?(base), do: base in Application.get_env(:pkghive_dashboard, :signing_for, [])

  defp auth_headers(base, path, json, cfg) do
    cond do
      signing?(base) -> {:ok, PkgHiveDashboard.Identity.sign_headers("POST", path, json)}
      bearer?(base, cfg) -> {:ok, [bearer(cfg)]}
      true -> {:error, "This dashboard does not have access to that core yet. Request access from the core menu."}
    end
  end

  # the token only ever goes to the pinned core it belongs to
  defp bearer?(base, cfg), do: is_binary(cfg[:core_token]) and base == cfg[:core_url] and base == (cfg[:token_url] || cfg[:core_url])
  defp bearer(cfg), do: {~c"authorization", String.to_charlist("Bearer " <> cfg[:core_token])}

  defp send_post(base, path, headers, json, timeout) do
    request = {String.to_charlist(base <> path), headers, ~c"application/json", json}

    case :httpc.request(:post, request, http_opts(base, timeout), body_format: :binary) do
      {:ok, {{_, code, _}, _h, body}} -> reply(code, decode(body))
      {:error, reason} -> {:error, "Could not reach the node: #{inspect(reason)}"}
    end
  end

  @doc "True when control calls are allowed from this dashboard."
  def secure?(base, cfg \\ Application.get_env(:pkghive_dashboard, :hive, [])) do
    cond do
      cfg[:allow_plain_control] == true -> true
      String.starts_with?(base, "https://") -> not is_nil(cfg[:core_cert])
      true -> false
    end
  end

  defp reply(code, {:ok, map}) when code in 200..299, do: {:ok, map}
  defp reply(401, _), do: {:error, "The node rejected this dashboard (wrong token, or its key is not approved)."}
  defp reply(429, _), do: {:error, "The node is blocking this address after failed attempts. Try again in a minute."}
  defp reply(409, _), do: {:error, "That job is already running on the node."}
  defp reply(_, {:ok, %{"error" => e}}) when is_binary(e), do: {:error, e}
  defp reply(code, _), do: {:error, "The node answered with HTTP #{code}."}

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, %{} = map} -> {:ok, map}
      _ -> :error
    end
  end

  defp ok_or_error({:ok, map}), do: {:ok, map}
  defp ok_or_error(_), do: :error

  defp pin_fun(pinned_der) do
    {fn
       cert, {:bad_cert, :selfsigned_peer}, state ->
         if der_of(cert) == pinned_der, do: {:valid, state}, else: {:fail, {:bad_cert, :pin_mismatch}}

       _cert, {:bad_cert, reason}, _state ->
         {:fail, {:bad_cert, reason}}

       _cert, {:extension, _}, state ->
         {:unknown, state}

       _cert, :valid, state ->
         {:valid, state}

       _cert, :valid_peer, state ->
         {:valid, state}
     end, :ok}
  end

  defp der_of(cert) when is_binary(cert), do: cert
  defp der_of(cert), do: :public_key.pkix_encode(:OTPCertificate, cert, :otp)

  defp http_opts(base, timeout) do
    [timeout: timeout, connect_timeout: timeout] ++ ssl_opts(base)
  end

  @doc false
  def ssl_opts(base) do
    cfg = Application.get_env(:pkghive_dashboard, :hive, [])

    cond do
      not String.starts_with?(base, "https://") ->
        []

      base == cfg[:core_url] and cfg[:core_cert] ->
        # Pinning: a self-signed certificate is accepted only if it is byte-identical to the pinned one.
        # The name inside it is not checked (nodes are reached by IP or container name).
        [ssl: [verify: :verify_peer, cacerts: [cfg[:core_cert]], server_name_indication: :disable,
               customize_hostname_check: [match_fun: fn _, _ -> true end],
               verify_fun: pin_fun(cfg[:core_cert])]]

      true ->
        [ssl: [verify: :verify_none]]
    end
  end
end
