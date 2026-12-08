defmodule PkgHiveDashboard.Hive.View do
  @moduledoc "Pure helpers that turn a snapshot into what each page shows."

  # Binary units, to match the node (max_cache_gb is GiB of disk, shown as GB like the config)
  @gb 1_073_741_824

  # ---------- formatting ----------
  def bytes(nil), do: "—"
  def bytes(n) when n >= 1_099_511_627_776, do: "#{trim(n / 1_099_511_627_776)} TB"
  def bytes(n) when n >= 1_073_741_824, do: "#{trim(n / 1_073_741_824)} GB"
  def bytes(n) when n >= 1_048_576, do: "#{trim(n / 1_048_576)} MB"
  def bytes(n) when n >= 1024, do: "#{trim(n / 1024)} KB"
  def bytes(n), do: "#{n} B"

  def gb(n), do: trim((n || 0) / @gb)

  defp trim(f) do
    r = if f >= 100, do: Float.round(f, 0), else: Float.round(f, 1)
    if r == trunc(r), do: Integer.to_string(trunc(r)), else: Float.to_string(r)
  end

  def pct(_part, whole) when whole in [0, nil], do: 0
  def pct(part, whole), do: min(100, round(part / whole * 100))

  def ago(nil, _now), do: ""
  def ago(t, now) do
    s = max(now - t, 0)
    cond do
      s < 60 -> "just now"
      s < 3600 -> "#{div(s, 60)} min ago"
      s < 86_400 -> "#{div(s, 3600)} hr ago"
      true -> "#{div(s, 86_400)} d ago"
    end
  end

  def release_label(%{"os" => "fedora", "release" => r}) when is_binary(r) and r != "", do: "F" <> r
  def release_label(%{"release" => r}) when is_binary(r) and r != "", do: r
  def release_label(_), do: nil

  @doc "fc45 -> F45, el9 -> EL9"
  def dist_label("fc" <> n), do: "F" <> n
  def dist_label("el" <> n), do: "EL" <> n
  def dist_label(""), do: "?"
  def dist_label(other), do: other

  def dist_name("fc" <> n), do: "Fedora " <> n
  def dist_name("el" <> n), do: "Enterprise Linux " <> n
  def dist_name(other), do: other

  def initials(%{role: :archive}), do: "▤"
  # First letter plus the last digit when the name has one (node1 -> N1, node2 -> N2), else two letters
  def initials(n) do
    l = label(n)

    case Regex.run(~r/(\d)\D*$/, l) do
      [_, d] -> String.upcase(String.slice(l, 0, 1)) <> d
      _ -> l |> String.slice(0, 2) |> String.upcase()
    end
  end

  def short_name(name), do: String.replace(name || "", ~r/^pkghive-/, "")

  @doc "Friendly node name: its hostname when known, else the mDNS name without the prefix"
  def label(%{host: host}) when is_binary(host) and host != "", do: host
  def label(n), do: short_name(n.name)

  def online(nodes), do: Enum.count(nodes, & &1.on)
  def self_node(snap), do: Enum.find(snap.nodes, &(&1.role == :self)) || hd(snap.nodes)
  def peers(snap), do: Enum.reject(snap.nodes, &(&1.role == :self))

  def hue_offset(name), do: Enum.at([140, 190, 250, 300, 100, 330], :erlang.phash2(name, 6))

  @doc """
  One line about a job the node ran (upgrade, prune, ...): nil if it never ran, otherwise what it is doing or how it ended.
  """
  def job_line(nil, _name, _now), do: nil
  def job_line(jobs, name, now) when is_map(jobs) do
    case jobs[name] do
      nil -> nil
      %{"state" => "running"} -> {:running, "Running…"}
      %{"state" => "failed"} = j -> {:error, "Failed: #{j["error"]}"}
      %{"state" => "done"} = j -> {job_ok(name, j["result"]), done_text(name, j["result"]) <> " · " <> ago(j["finished"] || j["at"], now)}
      _ -> nil
    end
  end
  def job_line(_, _, _), do: nil

  defp job_ok(_, %{"error" => e}) when is_binary(e) and e != "", do: :warn
  defp job_ok(_, _), do: :ok

  defp done_text(_, %{"error" => e}) when is_binary(e) and e != "", do: e
  defp done_text(n, %{"peer" => p, "cached" => c, "mirror" => m, "failed" => f}) when n in ["upgrade", "warm"] do
    "#{p} fetched from peers, #{c} already cached, #{m} from the mirror, #{f} failed"
  end
  defp done_text("prune", %{"files" => r} = res) when is_integer(r), do: "removed #{r} file#{if r != 1, do: "s"}, freed #{bytes(res["bytes"] || 0)}"
  defp done_text("prune", res) when is_map(res), do: "done"
  defp done_text(_, _), do: "done"

  @doc "Peers of the core that speak TLS, are online, and are not a core this dashboard already knows."
  def core_candidates(snap, known_urls) do
    snap.nodes
    |> Enum.filter(&(&1.role != :self and &1.on and &1.tls and is_binary(&1.fp) and &1.base not in known_urls))
    |> Enum.map(&%{url: &1.base, fp: &1.fp, name: label(&1)})
  end

  # ---------- overview ----------
  @ranges %{w1: {7, "7 days"}, m1: {30, "30 days"}, m3: {90, "90 days"}, all: {nil, "all time"}}

  @doc "Bandwidth saved (bytes fetched from peers instead of the mirror) over a range."
  def saved(snap, range) do
    {days, label} = Map.fetch!(@ranges, range)
    series = snap.stats.days |> Enum.sort() |> Enum.map(fn {d, b} -> {Date.from_iso8601!(d), b} end)
    today = Date.utc_today()

    {window, previous} =
      case days do
        nil -> {series, []}
        n ->
          from = Date.add(today, -(n - 1))
          before = Date.add(from, -n)
          {Enum.filter(series, fn {d, _} -> Date.compare(d, from) != :lt end),
           Enum.filter(series, fn {d, _} -> Date.compare(d, before) != :lt and Date.compare(d, from) == :lt end)}
      end

    total = window |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    prev = previous |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    delta =
      cond do
        days == nil and series != [] -> "since #{series |> hd() |> elem(0) |> Date.to_iso8601()}"
        days == nil -> "no transfers yet"
        prev > 0 and total >= prev -> "▲ #{round((total - prev) / prev * 100)}% vs previous"
        prev > 0 -> "▼ #{round((prev - total) / prev * 100)}% vs previous"
        total > 0 -> "first period with data"
        true -> "no transfers yet"
      end

    %{bytes: total, label: label, delta: delta, path: chart_path(window, total)}
  end

  defp chart_path(window, total) do
    points =
      case window |> Enum.map(&elem(&1, 1)) |> cumulative() do
        [] -> [0, 0]
        [one] -> [0, one]
        many -> many
      end

    n = length(points) - 1

    points
    |> Enum.with_index()
    |> Enum.map(fn {c, i} ->
      y = if total > 0, do: 140 - 126 * c / total, else: 140
      "#{if i == 0, do: "M", else: "L"}#{Float.round(640 * i / max(n, 1), 1)} #{Float.round(y * 1.0, 1)}"
    end)
    |> Enum.join(" ")
  end

  defp cumulative(list), do: Enum.scan(list, &(&1 + &2))

  def hit_rate(%{totals: t}) do
    peer = t["peer_count"] || 0
    all = peer + (t["fallback_count"] || 0)
    if all == 0, do: nil, else: round(peer / all * 100)
  end

  def upgrade_counts(snap) do
    items = snap.upgrades["items"] || []
    peer = Enum.count(items, &(&1["state"] in ["peer", "cached"]))
    %{total: length(items), peer: peer, mirror: length(items) - peer, state: snap.upgrades["state"],
      warnings: snap.upgrades["warnings"] || []}
  end

  def donors(snap) do
    snap.nodes
    |> Enum.map(fn n ->
      t = n.stats["totals"] || %{}
      %{node: n, bytes: t["served_bytes"] || 0, files: t["served_count"] || 0}
    end)
    |> Enum.filter(&(&1.bytes > 0))
    |> Enum.sort_by(& &1.bytes, :desc)
    |> Enum.take(3)
  end

  def activity(snap, limit \\ 6) do
    for e <- Enum.take(snap.stats.events, limit) do
      %{
        pkg: e["pkg"], tag: e["tag"], route: e["route"], hash: e["sha"] || "",
        size: if((e["size"] || 0) > 0, do: bytes(e["size"]), else: "—"), t: e["t"],
        kind: case e["kind"] do "peer" -> :ok; "fallback" -> :mirror; _ -> :rejected end
      }
    end
  end

  # ---------- packages ----------
  def matrix(snap, opts \\ []) do
    nodes = snap.nodes
    up_items = snap.upgrades["items"] || []
    upgradable = MapSet.new(up_items, &{&1["name"], &1["arch"]})
    mirror_only = MapSet.new(for u <- up_items, u["state"] == "mirror", do: {u["name"], u["arch"]})

    held =
      for {n, ni} <- Enum.with_index(nodes), item <- n.items, do: {ni, item}

    rows =
      held
      |> Enum.group_by(fn {_, i} -> {i["name"], i["arch"]} end)
      |> Enum.map(fn {{name, arch}, entries} -> row(name, arch, entries, length(nodes), upgradable) end)

    seen = MapSet.new(rows, &{&1.name, &1.arch})

    rows =
      rows ++
        for u <- up_items, not MapSet.member?(seen, {u["name"], u["arch"]}) do
          %{name: u["name"], arch: u["arch"], ver: "#{u["version"]}-#{u["release"]}", hash: short(u["sha256"]),
            repo: u["repo"], size: "—", dist: dist_of(u["release"]), upg: true,
            cells: List.duplicate({:n, nil}, length(nodes))}
        end

    all = Enum.sort_by(rows, & &1.name)
    arch = opts[:arch]
    dist = opts[:dist]
    scoped = all |> Enum.filter(&(arch in [nil, &1.arch])) |> Enum.filter(&(dist in [nil, &1.dist]))

    counts = %{
      all: length(scoped),
      upgradable: Enum.count(scoped, & &1.upg),
      lan: Enum.count(scoped, &lan?/1),
      mirror: Enum.count(scoped, &MapSet.member?(mirror_only, {&1.name, &1.arch}))
    }

    filtered =
      case opts[:filter] || :all do
        :all -> scoped
        :upgradable -> Enum.filter(scoped, & &1.upg)
        :lan -> Enum.filter(scoped, &lan?/1)
        :mirror -> Enum.filter(scoped, &MapSet.member?(mirror_only, {&1.name, &1.arch}))
      end

    %{
      rows: filtered,
      counts: counts,
      nodes: nodes,
      arches: all |> Enum.map(& &1.arch) |> Enum.uniq() |> Enum.sort(),
      dists: all |> Enum.map(& &1.dist) |> Enum.reject(&(&1 == "")) |> Enum.uniq() |> Enum.sort(:desc)
    }
  end

  def lan?(row), do: Enum.any?(row.cells, &(elem(&1, 0) == :h))

  defp row(name, arch, entries, ncols, upgradable) do
    items = entries |> Enum.map(&elem(&1, 1)) |> Enum.uniq_by(& &1["sha256"])
    newest = Enum.max(items, &(cmp_item(&1, &2) == :gt))
    nvr = fn i -> "#{i["version"]}-#{i["release"]}" end

    cells =
      for ni <- 0..(ncols - 1) do
        mine = for {^ni, i} <- entries, do: i

        cond do
          Enum.any?(mine, &(nvr.(&1) == nvr.(newest))) -> {:h, nil}
          Enum.any?(mine, &(&1["dist"] == newest["dist"])) -> {:o, nil}
          mine != [] -> {:x, dist_label(hd(mine)["dist"])}
          true -> {:n, nil}
        end
      end

    %{name: name, arch: arch, ver: nvr.(newest), hash: short(newest["sha256"]), repo: newest["repo"],
      size: bytes(newest["size"]), dist: newest["dist"] || "", upg: MapSet.member?(upgradable, {name, arch}),
      cells: cells}
  end

  defp cmp_item(a, b) do
    case rpmvercmp(a["version"], b["version"]) do
      0 -> if rpmvercmp(a["release"], b["release"]) >= 0, do: :gt, else: :lt
      1 -> :gt
      _ -> :lt
    end
  end

  defp dist_of(release) do
    case Regex.run(~r/\.((?:fc|el|eln)\d+)/, release || "") do
      [_, d] -> d
      _ -> ""
    end
  end

  defp short(nil), do: "—"
  defp short(sha), do: String.slice(sha, 0, 4) <> "…" <> String.slice(sha, -4, 4)

  @doc "Port of rpm's version comparison: 1 | 0 | -1"
  def rpmvercmp(a, b) when a == b, do: 0
  def rpmvercmp(a, b), do: vc(to_charlist(a || ""), to_charlist(b || ""))

  defp vc(a, b) do
    a = skip(a)
    b = skip(b)

    cond do
      a == [] and b == [] -> 0
      hd_is(a, ?~) or hd_is(b, ?~) ->
        cond do
          not hd_is(a, ?~) -> 1
          not hd_is(b, ?~) -> -1
          true -> vc(tl(a), tl(b))
        end
      hd_is(a, ?^) or hd_is(b, ?^) ->
        cond do
          a == [] -> -1
          b == [] -> 1
          not hd_is(a, ?^) -> 1
          not hd_is(b, ?^) -> -1
          true -> vc(tl(a), tl(b))
        end
      a == [] -> -1
      b == [] -> 1
      true ->
        num? = hd(a) in ?0..?9
        pred = if num?, do: &(&1 in ?0..?9), else: &(&1 in ?a..?z or &1 in ?A..?Z)
        {sa, ra} = Enum.split_while(a, pred)
        {sb, rb} = Enum.split_while(b, pred)

        cond do
          sb == [] -> if num?, do: 1, else: -1
          true ->
            {x, y} = if num?, do: {trim0(sa), trim0(sb)}, else: {sa, sb}

            cond do
              num? and length(x) != length(y) -> if length(x) > length(y), do: 1, else: -1
              x > y -> 1
              x < y -> -1
              true -> vc(ra, rb)
            end
        end
    end
  end

  defp hd_is([h | _], c), do: h == c
  defp hd_is([], _), do: false
  defp trim0(l), do: Enum.drop_while(l, &(&1 == ?0))
  defp skip(l), do: Enum.drop_while(l, &(not alnum?(&1) and &1 not in [?~, ?^]))
  defp alnum?(c), do: c in ?0..?9 or c in ?a..?z or c in ?A..?Z

  # ---------- vault ----------
  def vault(%{vault: nil}), do: nil

  def vault(snap) do
    v = snap.vault
    st = v.status
    node = Enum.find(snap.nodes, &(&1.name == v.node))
    used = st["bytes"] || 0
    limit = trunc((st["max_gb"] || 0) * @gb)

    releases =
      v.items
      |> Enum.group_by(&(&1["dist"] || ""))
      |> Enum.map(fn {dist, items} ->
        b = items |> Enum.map(&(&1["size"] || 0)) |> Enum.sum()
        %{tag: dist_label(dist), dist: dist, name: dist_name(dist), bytes: b, count: length(items),
          repos: items |> Enum.map(& &1["repo"]) |> Enum.uniq() |> Enum.sort() |> Enum.join(" · "),
          arches: items |> Enum.map(& &1["arch"]) |> Enum.uniq() |> Enum.sort(),
          pct: if(used > 0, do: round(b / used * 100), else: 0)}
      end)
      |> Enum.sort_by(& &1.bytes, :desc)

    top =
      v.items
      |> Enum.group_by(&{&1["name"], &1["dist"], &1["repo"]})
      |> Enum.map(fn {{name, dist, repo}, items} ->
        sorted = Enum.sort(items, &(cmp_item(&1, &2) == :lt))
        %{name: name, dist: dist, repo: repo, held: length(items),
          oldest: "#{hd(sorted)["version"]}-#{hd(sorted)["release"]}",
          bytes: items |> Enum.map(&(&1["size"] || 0)) |> Enum.sum()}
      end)
      |> Enum.sort_by(&{&1.held, &1.bytes}, :desc)
      |> Enum.take(6)

    totals = (node && node.stats["totals"]) || %{}

    %{
      node: node, name: v.node, status: st, used: used, limit: limit, free: max(limit - used, 0),
      rpms: st["packages"] || length(v.items), versions: st["versions"] || 0, releases: releases, top: top,
      served_bytes: totals["served_bytes"] || 0, served_count: totals["served_count"] || 0,
      keep: st["keep"] || %{}, last: st["last_run"] || %{}
    }
  end

  # ---------- settings ----------
  def settings(%{config: nil}), do: PkgHiveDashboard.Mock.default_settings()

  def settings(%{config: %{"settings" => s} = cfg, nodes: nodes}) do
    st = s["storage"] || %{}
    sh = s["sharing"] || %{}
    v = s["vault"] || %{}
    wm = s["warming"] || %{}
    keep = cfg["vault_keep"] || %{}
    arches = keep["arches"] || []

    detected =
      nodes |> Enum.map(&get_in(&1.tags, ["arch"])) |> Enum.reject(&is_nil/1)

    %{
      vault: v["enabled"] == true,
      vault_versions: v["versions"] || 8,
      vault_gb: round(v["max_gb"] || 1000),
      releases: Enum.map(keep["releases"] || [], &("F" <> String.replace(&1, ~r/\D/, ""))),
      arches: arches,
      known_arches: Enum.uniq(["x86_64", "aarch64"] ++ arches ++ detected),
      fill_peers: v["fill_peers"] != false,
      warm: wm["enabled"] == true,
      warm_cron: wm["schedule"] || "0 3 * * *",
      warm_mirror: wm["use_mirror"] != false,
      versions: st["max_versions"] || 3,
      cache_gb: round(st["max_cache_gb"] || 20),
      free_gb: round(st["min_free_gb"] || 5),
      eviction: String.to_existing_atom(st["eviction"] || "oldest"),
      use_peers: sh["use_peers"] != false,
      serve: sh["serve"] != false,
      port: sh["port"] || 5000
    }
  end

  @doc "The settings the node accepts over the control channel (vault releases/arches are not among them)."
  def control_settings(s) do
    %{
      "storage" => %{"max_versions" => s.versions, "max_cache_gb" => s.cache_gb * 1.0,
                     "eviction" => to_string(s.eviction), "min_free_gb" => s.free_gb * 1.0},
      "sharing" => %{"port" => s.port, "serve" => s.serve, "use_peers" => s.use_peers},
      "warming" => %{"enabled" => s.warm, "schedule" => s.warm_cron, "use_mirror" => s.warm_mirror},
      "vault" => %{"enabled" => s.vault, "versions" => s.vault_versions, "max_gb" => s.vault_gb * 1.0,
                   "fill_peers" => s.fill_peers}
    }
  end

  @doc "config.toml text for the settings the core really supports."
  def to_toml(s) do
    rels = s.releases |> Enum.map(&String.replace(&1, ~r/\D/, "")) |> Enum.map(&~s("#{&1}"))
    arches = Enum.map(s.arches, &~s("#{&1}"))

    """
    [storage]
    max_versions = #{s.versions}
    max_cache_gb = #{s.cache_gb}.0
    eviction = "#{s.eviction}"
    min_free_gb = #{s.free_gb}.0

    [sharing]
    port = #{s.port}
    serve = #{s.serve}
    use_peers = #{s.use_peers}

    [warming]
    enabled = #{s.warm}
    schedule = "#{s.warm_cron}"
    use_mirror = #{s.warm_mirror}

    [vault]
    enabled = #{s.vault}
    versions = #{s.vault_versions}
    max_gb = #{s.vault_gb}.0
    fill_peers = #{s.fill_peers}

    [vault_keep]
    releases = [#{Enum.join(rels, ", ")}]
    arches = [#{Enum.join(arches, ", ")}]
    """
  end

  # ---------- settings preview ----------
  @doc "What the chosen cache limits would do to the core node's cache right now."
  def preview(snap, s) do
    me = self_node(snap)
    items = me.items
    limit = s.cache_gb * @gb

    doomed =
      items
      |> Enum.group_by(&{&1["name"], &1["arch"]})
      |> Enum.flat_map(fn {_, group} ->
        group
        |> Enum.sort(&(cmp_item(&1, &2) == :gt))
        |> Enum.drop(s.versions)
      end)

    freed = doomed |> Enum.map(&(&1["size"] || 0)) |> Enum.sum()
    remaining = me.bytes - freed
    avg = if items == [], do: 0, else: me.bytes / length(items)
    over = max(remaining - limit, 0)
    extra = if avg > 0, do: ceil(over / avg), else: 0
    freed_all = freed + over

    %{
      used: gb(me.bytes),
      pct: min(100, pct(me.bytes, limit)),
      prune_files: length(doomed) + extra,
      free_after: gb((me.free_bytes || 0) + freed_all)
    }
  end
end
