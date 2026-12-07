defmodule PkgHiveDashboard.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      PkgHiveDashboardWeb.Telemetry,
      {DNSCluster, query: Application.get_env(:pkghive_dashboard, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: PkgHiveDashboard.PubSub},
      {PkgHiveDashboard.Hive, []},
      # Start a worker by calling: PkgHiveDashboard.Worker.start_link(arg)
      # {PkgHiveDashboard.Worker, arg},
      # Start to serve requests, typically the last entry
      PkgHiveDashboardWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: PkgHiveDashboard.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    PkgHiveDashboardWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
