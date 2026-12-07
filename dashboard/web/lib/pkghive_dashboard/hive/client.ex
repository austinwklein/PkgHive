defmodule PkgHiveDashboard.Hive.Client do
  @moduledoc "Tiny JSON GET against a PkgHive node, using Erlang's built-in :httpc."

  @callback get(base :: String.t(), path :: String.t()) :: {:ok, map()} | :error

  def get(base, path, timeout \\ 2500) do
    url = String.to_charlist(base <> path)

    case :httpc.request(:get, {url, []}, [timeout: timeout, connect_timeout: timeout],
           body_format: :binary
         ) do
      {:ok, {{_, 200, _}, _headers, body}} ->
        case Jason.decode(body) do
          {:ok, %{} = map} -> {:ok, map}
          _ -> :error
        end

      _ ->
        :error
    end
  end
end
