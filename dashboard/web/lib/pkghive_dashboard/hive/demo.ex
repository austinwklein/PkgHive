defmodule PkgHiveDashboard.Hive.Demo do
  @moduledoc "A believable fake hive in the same shape as a live snapshot (used when no core is configured)."
  alias PkgHiveDashboard.Mock

  @gb 1_073_741_824

  def snapshot(name \\ "Demo hive", error \\ nil) do
    nodes = [self_node() | peers(6)]
    vault_node = Enum.find(nodes, & &1.vault?)

    %{
      mode: :demo,
      core_url: nil,
      name: name,
      at: System.system_time(:second),
      error: error,
      stale: false,
      nodes: nodes,
      vault: %{node: vault_node.name, ip: vault_node.ip, status: vault_status(), items: vault_items()},
      upgrades: upgrades(),
      config: nil,
      stats: stats()
    }
  end

  def self_node do
    s = Mock.self_node()

    base(s.name, s.ip, :self, false, 8.1, 20, 112, 12.3, 0, ["F43"])
    |> Map.put(:items, items_for(["fedora-build", "nextcloud-vm", "dev-sandbox", "vault-01"], "this-node"))
  end

  @doc "`n` demo peers, in the same shape as live nodes."
  def peers(n) do
    for m <- Mock.nodes(n) do
      archive = m.role == :archive
      node = base(m.name, m.ip, if(archive, do: :archive, else: :peer), archive, m.gb, m.cap, m.rpms, m.served, m.ms, m.rel)
      node = if m.on, do: node, else: %{node | on: false, ms: nil}
      %{node | items: items_for(Mock.pkg_nodes(), m.name)}
    end
  end

  defp base(name, ip, role, vault?, gb, cap, rpms, served, ms, rel) do
    %{
      id: "demo-" <> name,
      name: name,
      host: name,
      ip: ip,
      port: 5000,
      base: nil,
      version: "0.1.0-dev",
      tags: %{"os" => "fedora", "release" => hd(rel) |> String.trim_leading("F"), "arch" => "x86_64"},
      plugins: if(vault?, do: ["core", "vault"], else: ["core"]),
      plugin_status: %{},
      jobs: %{},
      tls: false,
      fp: nil,
      access_pending: 0,
      role: role,
      vault?: vault?,
      on: true,
      ms: ms,
      bytes: round(gb * @gb),
      rpms: rpms,
      cap_bytes: cap * @gb,
      free_bytes: 41 * @gb,
      versions: if(vault?, do: 8, else: 3),
      serve: true,
      uptime_s: 86_400 * 3,
      stats: %{"totals" => %{"served_bytes" => round(served * @gb), "served_count" => round(served * 12)}},
      items: []
    }
  end

  # Items a node holds, derived from the demo package matrix
  defp items_for(columns, name) do
    idx = Enum.find_index(columns, &(&1 == name))

    Mock.packages()
    |> Enum.flat_map(fn p ->
      cell = if idx, do: Enum.at(p.cells, idx), else: :h
      [ver, rel] = String.split(p.ver, "-", parts: 2)

      case cell do
        :h -> [item(p.name, ver, rel, p.repo, 40 * 1_000_000)]
        :o -> [item(p.name, ver, "0." <> rel, p.repo, 38 * 1_000_000)]
        :x -> [item(p.name, ver, String.replace(rel, "fc43", "fc42"), p.repo, 40 * 1_000_000)]
        _ -> []
      end
    end)
  end

  def item(name, version, release, repo, size) do
    dist = case Regex.run(~r/\.(fc|el)(\d+)/, release) do
      [_, k, v] -> k <> v
      _ -> ""
    end

    file = "#{name}-#{version}-#{release}.x86_64.rpm"

    %{
      "sha256" => :crypto.hash(:sha256, file) |> Base.encode16(case: :lower),
      "file" => file, "size" => size, "repo" => repo, "name" => name, "version" => version,
      "release" => release, "arch" => "x86_64", "dist" => dist
    }
  end

  defp vault_status do
    %{"enabled" => true, "packages" => 5812, "bytes" => 412 * @gb, "versions" => 8, "max_gb" => 1000.0,
      "fill_peers" => true, "verify" => "rpm", "keep" => %{"releases" => ["43", "42", "44"], "arches" => ["x86_64"]},
      "last_run" => %{"at" => System.system_time(:second) - 90, "fetched" => 3, "rejected" => 0, "pruned" => 1, "errors" => []}}
  end

  defp vault_items do
    for {n, v} <- [{"kernel-core", 8}, {"firefox", 8}, {"libreoffice-core", 4}],
        i <- 1..v,
        {rel, dist} <- [{"fc43", "fc43"}, {"fc42", "fc42"}] do
      %{(item(n, "#{i}.0.#{i}", "1.#{rel}", "updates", 80 * 1_000_000)) | "dist" => dist}
    end
  end

  defp upgrades do
    items =
      for p <- Mock.packages(), p.upg do
        [ver, rel] = String.split(p.ver, "-", parts: 2)
        %{"name" => p.name, "version" => ver, "release" => rel, "arch" => "x86_64", "repo" => p.repo,
          "sha256" => nil, "state" => if(Mock.lan?(p), do: "peer", else: "mirror"), "donor" => nil}
      end

    %{"state" => "ready", "at" => System.system_time(:second), "items" => items, "error" => nil}
  end

  defp stats do
    today = Date.utc_today()

    days =
      for i <- 0..119, into: %{} do
        {Date.to_iso8601(Date.add(today, -i)), round((0.9 + 0.5 * :math.sin(i / 4) + (120 - i) / 150) * @gb)}
      end

    events =
      for i <- 0..7 do
        a = Mock.activity_at(i)
        kind = %{ok: "peer", mirror: "fallback", rejected: "rejected"}[a.kind]
        %{"t" => System.system_time(:second) - i * 700, "kind" => kind, "pkg" => a.pkg, "route" => a.route,
          "sha" => a.hash, "size" => 40 * 1_000_000, "tag" => a.tag, "node" => "demo"}
      end

    %{totals: %{"served_bytes" => 80 * @gb, "served_count" => 820, "peer_bytes" => 48 * @gb,
                "peer_count" => 312, "fallback_count" => 46, "rejected_count" => 1},
      days: days, events: events}
  end
end
