defmodule PkgHiveDashboardWeb.Origin do
  @moduledoc """
  Which browser origins may open the LiveView websocket.

  Behind a TLS reverse proxy the dashboard sees plain http on port 4000, so Phoenix's
  `check_origin: :conn` never matches the public https name. Instead accept:

    * the configured public name (PHX_HOST),
    * extra names from PHX_ORIGINS (comma separated),
    * `localhost` and IP addresses, for opening the dashboard directly on the LAN.

  A page on any other site cannot open the socket.
  """

  def allowed?(%URI{host: host}) when is_binary(host) do
    host in names() or host == "localhost" or match?({:ok, _}, :inet.parse_address(String.to_charlist(host)))
  end

  def allowed?(_), do: false

  defp names do
    extra = "PHX_ORIGINS" |> System.get_env("") |> String.split(",", trim: true) |> Enum.map(&String.trim/1)
    [System.get_env("PHX_HOST") | extra] |> Enum.reject(&(&1 in [nil, ""]))
  end
end
