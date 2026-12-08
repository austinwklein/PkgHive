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

      is_nil(cfg[:core_token]) ->
        {:error, "No control token is configured (PKGHIVE_CORE_TOKEN_FILE)."}

      not secure?(base, cfg) ->
        {:error, "Refusing to send the token without TLS and a pinned certificate (PKGHIVE_CORE_CERT)."}

      true ->
        request = {String.to_charlist(base <> path),
                   [{~c"authorization", String.to_charlist("Bearer " <> cfg[:core_token])}],
                   ~c"application/json", Jason.encode!(payload)}

        case :httpc.request(:post, request, http_opts(base, timeout), body_format: :binary) do
          {:ok, {{_, code, _}, _h, body}} -> reply(code, decode(body))
          {:error, reason} -> {:error, "Could not reach the node: #{inspect(reason)}"}
        end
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
  defp reply(401, _), do: {:error, "The node rejected the token."}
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
