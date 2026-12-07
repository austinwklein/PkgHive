defmodule PkgHiveDashboardWeb.HiveSync do
  @moduledoc "on_mount hook: every LiveView gets `@snap` and is kept current as the hive changes."
  import Phoenix.Component, only: [assign: 3]
  alias Phoenix.LiveView
  alias PkgHiveDashboard.Hive

  def on_mount(:default, _params, _session, socket) do
    if LiveView.connected?(socket), do: Hive.subscribe()

    socket =
      socket
      |> assign(:snap, Hive.snapshot())
      |> LiveView.attach_hook(:hive_sync, :handle_info, fn
        {:hive, snap}, socket -> {:cont, assign(socket, :snap, snap)}
        _other, socket -> {:cont, socket}
      end)

    {:cont, socket}
  end
end
