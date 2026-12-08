defmodule PkgHiveDashboard.Hive do
  @moduledoc """
  Holds the latest snapshot of the hive and keeps it fresh.

  With PKGHIVE_CORE_URL set, it polls that core node (status + peers every few
  seconds, inventories and config less often). Without it, or while the core
  is unreachable at startup, pages show demo data and say so.

  Pages call `snapshot/0` and `subscribe/0`; they never talk to nodes directly.
  """
  use GenServer
  alias PkgHiveDashboard.Hive.{Build, Client, Demo}

  @topic "hive"
  @full_every 6

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  def snapshot, do: GenServer.call(__MODULE__, :snapshot)
  def subscribe, do: Phoenix.PubSub.subscribe(PkgHiveDashboard.PubSub, @topic)
  def refresh, do: GenServer.cast(__MODULE__, :poll)

  @doc "Point the poller at another core (the dashboard shows one core at a time)."
  def use_core(url), do: GenServer.call(__MODULE__, {:use_core, url})

  @doc "Replace the snapshot (used by tests) and tell every page."
  def put_snapshot(snap), do: GenServer.call(__MODULE__, {:put, snap})

  @impl true
  def init(opts) do
    cfg = Application.get_env(:pkghive_dashboard, :hive, []) |> Keyword.merge(opts) |> Map.new()
    name = cfg[:name] || "Your hive"
    state = %{cfg: cfg, name: name, tick: 0, busy: false, snap: Demo.snapshot(name)}
    if cfg[:core_url], do: send(self(), :poll)
    {:ok, state}
  end

  @impl true
  def handle_call(:snapshot, _from, state), do: {:reply, state.snap, state}

  def handle_call({:use_core, url}, _from, state) do
    cfg = Map.put(state.cfg, :core_url, url)
    snap = Demo.snapshot(state.name, "Connecting to #{url}…")
    broadcast(snap)
    send(self(), :poll)
    {:reply, :ok, %{state | cfg: cfg, snap: snap, tick: 0}}
  end

  def handle_call({:put, snap}, _from, state) do
    broadcast(snap)
    {:reply, :ok, %{state | snap: snap}}
  end

  @impl true
  def handle_cast(:poll, state), do: handle_info(:poll, state)

  @impl true
  def handle_info(:poll, %{busy: true} = state), do: {:noreply, state}

  def handle_info(:poll, %{cfg: %{core_url: url}} = state) when is_binary(url) do
    parent = self()
    client = state.cfg[:client] || Client
    prev = if state.snap.mode == :live, do: state.snap
    full? = prev == nil or rem(state.tick, @full_every) == 0
    name = state.name

    Task.start(fn ->
      result =
        try do
          Build.snapshot(client, url, prev, full?, name)
        rescue
          e -> {:crash, Exception.message(e)}
        end

      send(parent, {:polled, url, result})
    end)

    {:noreply, %{state | busy: true}}
  end

  def handle_info(:poll, state), do: {:noreply, state}

  # the person switched cores while this poll was running: drop its answer and poll the new one
  def handle_info({:polled, url, _result}, %{cfg: %{core_url: current}} = state) when url != current do
    send(self(), :poll)
    {:noreply, %{state | busy: false}}
  end

  def handle_info({:polled, _url, result}, state) do
    snap =
      case {result, state.snap} do
        {{:ok, snap}, _} -> snap
        {_, %{mode: :live} = old} -> %{old | stale: true, error: "Lost contact with #{state.cfg.core_url}"}
        _ -> Demo.snapshot(state.name, "Cannot reach the core node at #{state.cfg.core_url}. Showing demo data.")
      end

    broadcast(snap)
    Process.send_after(self(), :poll, state.cfg[:poll_ms] || 5000)
    {:noreply, %{state | snap: snap, busy: false, tick: state.tick + 1}}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp broadcast(snap), do: Phoenix.PubSub.broadcast(PkgHiveDashboard.PubSub, @topic, {:hive, snap})
end
