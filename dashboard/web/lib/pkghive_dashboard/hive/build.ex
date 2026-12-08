defmodule PkgHiveDashboard.Hive.Build do
  @moduledoc """
  Builds a snapshot of the hive from the core node's JSON endpoints.

  A snapshot is a plain map every page renders from, in live and demo mode alike:

      %{mode: :live | :demo, core_url, name, at, error, stale,
        nodes: [node],           # the core node first, then its peers
        vault: nil | %{node: name, status: map, items: [item]},
        upgrades: %{"state" => .., "items" => [..]},
        config: nil | map,
        stats: %{totals, days, events}}
  """

  @doc "Returns {:ok, snapshot} or :error when the core node cannot be reached."
  def snapshot(client, base, prev, full?, name) do
    with {:ok, st} <- client.get(base, "/status"),
         {:ok, peers} <- client.get(base, "/peers") do
      peers = Map.get(peers, "peers", [])
      known = known_items(prev)

      self_node = st |> to_node(base, 0, :self) |> with_items(client, full?, known)

      peer_nodes =
        peers
        |> Task.async_stream(&peer_node(client, &1, full?, known),
          max_concurrency: 8,
          timeout: 8000,
          on_timeout: :kill_task,
          ordered: true
        )
        |> Enum.zip(peers)
        |> Enum.map(fn
          {{:ok, n}, _} -> n
          {_, p} -> offline(p)
        end)

      nodes = [self_node | peer_nodes]

      {:ok,
       %{
         mode: :live,
         core_url: base,
         name: name,
         at: System.system_time(:second),
         error: nil,
         stale: false,
         nodes: nodes,
         vault: vault(client, nodes, full?, prev),
         upgrades: upgrades(client, base),
         config: config(client, base, full?, prev),
         stats: aggregate(nodes)
       }}
    else
      _ -> :error
    end
  end

  # ---- nodes ----

  def to_node(st, base, ms, role) do
    plugins = st["plugins"] || ["core"]
    cache = st["cache"] || %{}

    %{
      id: st["id"],
      name: st["name"] || st["host"] || "unknown",
      host: st["host"],
      ip: st["ip"],
      port: st["port"],
      base: base,
      version: st["version"],
      tags: st["tags"] || %{},
      plugins: plugins,
      plugin_status: st["plugin_status"] || %{},
      jobs: st["jobs"] || %{},
      tls: get_in(st, ["tls", "enabled"]) == true,
      fp: get_in(st, ["tls", "fingerprint"]),
      access_pending: get_in(st, ["access", "pending"]) || 0,
      role: role_for(role, plugins),
      vault?: "vault" in plugins,
      on: true,
      ms: ms,
      bytes: cache["bytes"] || 0,
      rpms: cache["packages"] || 0,
      cap_bytes: cache["limit_bytes"] || 0,
      free_bytes: cache["disk_free_bytes"],
      versions: cache["versions"],
      serve: get_in(st, ["sharing", "serve"]),
      uptime_s: st["uptime_s"],
      stats: st["stats"] || %{},
      items: []
    }
  end

  defp role_for(:self, _), do: :self
  defp role_for(_, plugins), do: if("vault" in plugins, do: :archive, else: :peer)

  defp peer_node(client, peer, full?, known) do
    base = peer_base(peer)
    t0 = System.monotonic_time(:millisecond)

    case client.get(base, "/status") do
      {:ok, st} ->
        ms = System.monotonic_time(:millisecond) - t0
        st |> to_node(base, ms, :peer) |> with_items(client, full?, known)

      :error ->
        offline(peer)
    end
  end

  def offline(peer) do
    plugins = peer["plugins"] || ["core"]

    %{
      id: peer["id"],
      name: peer["name"] || "unknown",
      host: nil,
      ip: List.first(peer["addresses"] || []),
      port: peer["port"],
      base: peer_base(peer),
      version: peer["version"],
      tags: peer["tags"] || %{},
      plugins: plugins,
      plugin_status: %{},
      jobs: %{},
      tls: peer["tls"] == true,
      fp: peer["fp"],
      access_pending: 0,
      role: role_for(:peer, plugins),
      vault?: "vault" in plugins,
      on: false,
      ms: nil,
      bytes: 0,
      rpms: 0,
      cap_bytes: 0,
      free_bytes: nil,
      versions: nil,
      serve: nil,
      uptime_s: nil,
      stats: %{},
      items: []
    }
  end

  defp peer_base(peer) do
    scheme = if peer["tls"] == true, do: "https", else: "http"
    "#{scheme}://#{List.first(peer["addresses"] || [""])}:#{peer["port"]}"
  end

  # Inventories can be large, so they are only re-read on "full" polls.
  defp with_items(%{on: true} = n, client, true, _known) do
    case client.get(n.base, "/inventory") do
      {:ok, %{"items" => items}} -> %{n | items: items}
      _ -> n
    end
  end

  defp with_items(n, _client, _full, known), do: %{n | items: Map.get(known, n.id, [])}

  defp known_items(%{nodes: nodes}), do: Map.new(nodes, &{&1.id, &1.items})
  defp known_items(_), do: %{}

  # ---- the rest ----

  defp vault(client, nodes, full?, prev) do
    case Enum.find(nodes, &(&1.vault? and &1.on)) do
      nil ->
        nil

      n ->
        old = prev && prev.vault && prev.vault.node == n.name && prev.vault.items

        items =
          cond do
            full? or !old ->
              case client.get(n.base, "/vault/inventory") do
                {:ok, %{"items" => items}} -> items
                _ -> old || []
              end

            true ->
              old
          end

        %{node: n.name, ip: n.ip, status: n.plugin_status["vault"] || %{}, items: items}
    end
  end

  defp upgrades(client, base) do
    case client.get(base, "/upgrades") do
      {:ok, %{"items" => _} = up} -> up
      _ -> %{"state" => "unavailable", "items" => []}
    end
  end

  defp config(client, base, true, _prev) do
    case client.get(base, "/config") do
      {:ok, cfg} -> cfg
      _ -> nil
    end
  end

  defp config(_client, _base, false, prev), do: prev && prev.config

  @totals ~w(served_bytes served_count peer_bytes peer_count fallback_count rejected_count)

  def aggregate(nodes) do
    totals =
      for k <- @totals, into: %{} do
        {k, nodes |> Enum.map(&(get_in(&1.stats, ["totals", k]) || 0)) |> Enum.sum()}
      end

    days =
      nodes
      |> Enum.flat_map(&Map.to_list(Map.get(&1.stats, "days") || %{}))
      |> Enum.reduce(%{}, fn {d, b}, acc -> Map.update(acc, d, b, &(&1 + b)) end)

    events =
      nodes
      |> Enum.flat_map(fn n ->
        for e <- Map.get(n.stats, "events") || [], do: Map.put(e, "node", n.name)
      end)
      |> Enum.sort_by(& &1["t"], :desc)
      |> Enum.take(30)

    %{totals: totals, days: days, events: events}
  end
end
