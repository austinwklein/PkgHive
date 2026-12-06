defmodule PkgHiveDashboardWeb.Toast do
  @moduledoc "on_mount hook giving every LiveView a self-clearing toast: Toast.push(socket, \"msg\")."
  import Phoenix.Component, only: [assign: 3]
  alias Phoenix.LiveView

  def on_mount(:default, _params, _session, socket) do
    socket =
      socket
      |> assign(:toast, nil)
      |> LiveView.attach_hook(:toast_clear, :handle_info, fn
        {:clear_toast, ref}, socket ->
          case socket.assigns.toast do
            {^ref, _, _} -> {:halt, assign(socket, :toast, nil)}
            _ -> {:halt, socket}
          end

        _other, socket ->
          {:cont, socket}
      end)

    {:cont, socket}
  end

  def push(socket, msg, kind \\ :ok) do
    ref = System.unique_integer([:positive])
    if LiveView.connected?(socket), do: Process.send_after(self(), {:clear_toast, ref}, 4200)
    assign(socket, :toast, {ref, msg, kind})
  end
end
