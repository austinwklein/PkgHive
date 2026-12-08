defmodule PkgHiveDashboardWeb.HiveSync do
  @moduledoc """
  on_mount hook: every LiveView gets `@snap` (kept current as the hive changes) and the core menu:
  `@cores` (known cores and this dashboard's access to each) and `@core_confirm` (a core waiting for a person
  to confirm its fingerprint). The menu's events are handled here so no page has to know about them.
  """
  import Phoenix.Component, only: [assign: 3]
  alias Phoenix.LiveView
  alias PkgHiveDashboard.{Cores, Hive}
  alias PkgHiveDashboardWeb.Toast

  def on_mount(:default, _params, _session, socket) do
    if LiveView.connected?(socket), do: Hive.subscribe()

    socket =
      socket
      |> assign(:snap, Hive.snapshot())
      |> assign(:cores, Cores.summary())
      |> assign(:core_confirm, nil)
      |> LiveView.attach_hook(:hive_sync, :handle_info, fn
        {:hive, snap}, socket -> {:cont, socket |> assign(:snap, snap) |> assign(:cores, Cores.summary())}
        _other, socket -> {:cont, socket}
      end)
      |> LiveView.attach_hook(:core_menu, :handle_event, &event/3)

    {:cont, socket}
  end

  defp event("core:switch", %{"url" => url}, socket) do
    case Cores.activate(url) do
      :ok -> {:halt, socket |> assign(:cores, Cores.summary()) |> Toast.push("Switched core. Asking it for access if needed.")}
      {:error, msg} -> {:halt, Toast.push(socket, msg, :error)}
    end
  end

  # Look at a core's certificate and show its fingerprint; nothing is trusted until a person confirms.
  defp event("core:lookup", %{"url" => url} = params, socket) do
    case Cores.lookup(url) do
      {:ok, found} ->
        advertised = params["fp"]
        {:halt, assign(socket, :core_confirm, Map.put(found, :advertised, advertised))}

      {:error, msg} ->
        {:halt, Toast.push(socket, msg, :error)}
    end
  end

  defp event("core:trust", _, %{assigns: %{core_confirm: %{url: url, der: der}}} = socket) do
    with :ok <- Cores.trust(url, der, nil), :ok <- Cores.activate(url) do
      {:halt, socket |> assign(:core_confirm, nil) |> assign(:cores, Cores.summary()) |> Toast.push("Trusted. Asking for access.")}
    else
      {:error, msg} -> {:halt, Toast.push(socket, msg, :error)}
    end
  end

  defp event("core:cancel", _, socket), do: {:halt, assign(socket, :core_confirm, nil)}

  defp event("core:request", _, socket) do
    state = Cores.request_access()
    {:halt, socket |> assign(:cores, Cores.summary()) |> Toast.push(request_message(state), if(state == :offline, do: :error, else: :ok))}
  end

  defp event("core:forget", %{"url" => url}, socket) do
    Cores.forget(url)
    {:halt, assign(socket, :cores, Cores.summary())}
  end

  defp event(_, _, socket), do: {:cont, socket}

  defp request_message(:approved), do: "This dashboard has access."
  defp request_message(:pending), do: "Asked. The core's owner approves it in the core's terminal screen or in a dashboard that already has access."
  defp request_message(_), do: "Could not reach the core."
end
