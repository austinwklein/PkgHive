defmodule PkgHiveDashboardWeb.Router do
  use PkgHiveDashboardWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {PkgHiveDashboardWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  scope "/", PkgHiveDashboardWeb do
    pipe_through :browser

    live_session :default, on_mount: [{PkgHiveDashboardWeb.Toast, :default}, {PkgHiveDashboardWeb.HiveSync, :default}] do
      live "/", OverviewLive
      live "/network", NetworkLive
      live "/packages", PackagesLive
      live "/vault", VaultLive
      live "/settings", SettingsLive
      live "/access", AccessLive
    end
  end
end
