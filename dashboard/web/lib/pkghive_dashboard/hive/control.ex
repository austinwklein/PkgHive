defmodule PkgHiveDashboard.Hive.Control do
  @moduledoc """
  Starts work on the core node: fetch from peers, warm, prune, change settings.

  Pages call `call/2` and show the result; they never talk to a node themselves. Tests replace the
  transport with `Application.put_env(:pkghive_dashboard, :control_fun, fn action, body -> ... end)`.
  """
  alias PkgHiveDashboard.Hive.Client

  @doc "Can this dashboard act on the core node?"
  def available? do
    cfg = Application.get_env(:pkghive_dashboard, :hive, [])

    Application.get_env(:pkghive_dashboard, :control_fun) != nil or
      (is_binary(cfg[:core_url]) and Client.secure?(cfg[:core_url], cfg) and
         (Client.signing?(cfg[:core_url]) or
            (is_binary(cfg[:core_token]) and cfg[:core_url] == (cfg[:token_url] || cfg[:core_url]))))
  end

  @doc "{:ok, map} | {:error, message}"
  def call(action, body \\ %{}) when is_binary(action) do
    case Application.get_env(:pkghive_dashboard, :control_fun) do
      nil ->
        cfg = Application.get_env(:pkghive_dashboard, :hive, [])

        if cfg[:core_url],
          do: Client.post(cfg[:core_url], "/control/" <> action, body),
          else: {:error, "No core node is configured."}

      fun ->
        fun.(action, body)
    end
  end
end
