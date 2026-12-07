defmodule PkgHiveDashboard.Mock do
  @moduledoc """
  Fake data for the prototype. Everything here gets replaced by real calls to
  the PkgHive nodes' /status and /peers endpoints later.
  """

  @names ~w(vault-01 fedora-build nextcloud-vm dev-sandbox media-vm test-vm ci-runner kube-w1 kube-w2 pi-hole backup-box lab-dns)
  @rel [["F43"], ["F43"], ["F43", "F42"], ["F43"], ["F42"], ["F43"]]
  @offsets [140, 190, 250, 300, 100, 330]

  # ---------- network ----------
  def nodes(n) do
    for i <- 0..(n - 1)//1 do
      name = Enum.at(@names, i) || "lab-node-" <> String.pad_leading("#{i + 1}", 2, "0")
      archive = i == 0

      %{
        name: name,
        role: if(archive, do: :archive, else: :peer),
        on: name != "test-vm" and rem(i, 7) != 5,
        gb: if(archive, do: 412, else: 4 + rem(i * 37, 17)),
        cap: if(archive, do: 1000, else: 20),
        rpms: if(archive, do: 5812, else: 80 + rem(i * 53, 160)),
        served: if(archive, do: 26.8, else: Float.round((3 + rem(i * 29, 19)) * 1.0, 1)),
        ms: 1 + rem(i * 3, 9),
        ip: "192.168.1.#{20 + i}",
        rel: if(archive, do: ["F43", "F42"], else: Enum.at(@rel, rem(i, 6))),
        off: Enum.at(@offsets, rem(i, 6))
      }
    end
  end

  def self_node,
    do: %{name: "this-node", role: :self, on: true, gb: 8.1, cap: 20, rpms: 112, served: 12.3,
          ms: 0, ip: "192.168.1.10", rel: ["F43"]}

  @cx 410
  @cy 300
  def cx, do: @cx
  def cy, do: @cy

  @doc "Returns {positions, hex_radius, dense?} for `total` peers. Handles any count."
  def layout(total) do
    shown = min(total, 36)
    rings = cond do shown <= 6 -> 1; shown <= 18 -> 2; true -> 3 end
    geo = case rings do
      1 -> [{210, 160}]
      2 -> [{165, 135}, {335, 240}]
      3 -> [{135, 110}, {255, 195}, {372, 262}]
    end
    caps = [6, 12, 18]
    r = cond do shown <= 6 -> 46; shown <= 18 -> 36; true -> 27 end

    {pos, _} =
      Enum.reduce(0..(rings - 1), {[], shown}, fn k, {acc, left} ->
        m = if k == rings - 1, do: left, else: min(Enum.at(caps, k), left)
        {rx, ry} = Enum.at(geo, k)
        start =
          -90 + if(k == 0 and m == 1, do: 35, else: 0) +
            if(rem(k, 2) == 1, do: 180 / max(m, 1), else: 0) +
            if(k == 0 and m < 6, do: (case m do 2 -> 90; 3 -> 30; _ -> 0 end), else: 0)

        ring =
          for j <- 0..(m - 1)//1 do
            a = (start + 360 * j / m) * :math.pi() / 180
            %{x: @cx + rx * :math.cos(a), y: @cy + ry * :math.sin(a)}
          end

        {acc ++ ring, left - m}
      end)

    {pos, r, r < 30}
  end

  def hex_points(r, cx \\ 0, cy \\ 0) do
    Enum.map_join(0..5, " ", fn k ->
      a = (-90 + 60 * k) * :math.pi() / 180
      "#{f(cx + r * :math.cos(a))},#{f(cy + r * :math.sin(a))}"
    end)
  end

  def f(x), do: :erlang.float_to_binary(x * 1.0, decimals: 1)

  def initials(%{role: :archive}), do: "▤"
  def initials(%{name: "lab-node-" <> n}), do: n |> String.trim_leading("0")
  def initials(%{name: name}), do: String.slice(name, 0, 2)

  # ---------- activity ----------
  @acts [
    {"kernel-core 6.12.9-200", "F43 · updates", "vault-01 → dev-sandbox", "3f9a…c21e", "78.4 MB", :ok},
    {"firefox 134.0-1", "F43 · updates", "nextcloud-vm → fedora-build", "a71b…09d4", "64.1 MB", :ok},
    {"gcc 14.2.1-6", "F43 · fedora", "No donor held this hash", "", "38.9 MB", :mirror},
    {"libvirt 10.6.0-1", "F43 · updates", "Hash mismatch from test-vm · discarded", "", "—", :rejected},
    {"systemd 256.11-1", "F43 · updates", "fedora-build → media-vm", "91de…4b10", "5.2 MB", :ok},
    {"python3 3.13.1-2", "F43 · fedora", "vault-01 → ci-runner", "07bc…fa33", "26.0 MB", :ok},
    {"mesa-dri-drivers 24.3.2", "F43 · updates", "dev-sandbox → media-vm", "e2c4…18ab", "42.7 MB", :ok},
    {"openssl 3.2.2-4", "F42 · updates", "vault-01 → kube-w1", "5d10…77ce", "1.4 MB", :ok}
  ]
  def activity_at(i) do
    {pkg, tag, route, hash, size, kind} = Enum.at(@acts, rem(i, length(@acts)))
    %{id: i, pkg: pkg, tag: tag, route: route, hash: hash, size: size, kind: kind}
  end

  # ---------- packages ----------
  # cells per node: [fedora-build, nextcloud-vm, dev-sandbox, vault-01]
  # h=hash match, o=older, x=other release, n=missing
  def packages do
    [
      %{name: "kernel-core", ver: "6.12.9-200.fc43", hash: "3f9a…c21e", repo: "updates", size: "78 MB", cells: ~w(h h x h)a, upg: true},
      %{name: "firefox", ver: "134.0-1.fc43", hash: "a71b…09d4", repo: "updates", size: "64 MB", cells: ~w(n h h h)a, upg: true},
      %{name: "gcc", ver: "14.2.1-6.fc43", hash: "5c02…e7aa", repo: "fedora", size: "39 MB", cells: ~w(n n n n)a, upg: true},
      %{name: "systemd", ver: "256.11-1.fc43", hash: "91de…4b10", repo: "updates", size: "5.2 MB", cells: ~w(h h o h)a, upg: false},
      %{name: "python3", ver: "3.13.1-2.fc43", hash: "07bc…fa33", repo: "fedora", size: "26 MB", cells: ~w(h n h h)a, upg: false},
      %{name: "libvirt", ver: "10.6.0-1.fc43", hash: "d84e…2c91", repo: "updates", size: "9.8 MB", cells: ~w(o n h h)a, upg: true}
    ]
  end
  def pkg_nodes, do: ["fedora-build", "nextcloud-vm", "dev-sandbox", "vault-01"]
  def lan?(p), do: Enum.any?(p.cells, &(&1 == :h))

  # ---------- vault ----------
  def releases do
    [
      %{tag: "F43", name: "Fedora 43", repos: "fedora · updates · rpmfusion", pct: 52, size: "214 GB", rpms: "2,904 RPMs", tone: :accent},
      %{tag: "F42", name: "Fedora 42", repos: "fedora · updates", pct: 30, size: "124 GB", rpms: "1,977 RPMs", tone: :info},
      %{tag: "F44", name: "Fedora 44", repos: "fedora · updates-testing", pct: 18, size: "74 GB", rpms: "931 RPMs", tone: :ok}
    ]
  end

  # ---------- settings ----------
  def default_settings do
    %{
      vault: false, vault_versions: 8, vault_gb: 1000, vault_eviction: :oldest,
      releases: ["F44", "F43", "F42"], arches: ["x86_64", "aarch64"],
      known_arches: ["x86_64", "aarch64", "ppc64le", "s390x"],
      fill_peers: true, mirror_sync: false,
      warm: false, warm_cron: "0 3 * * *", warm_scope: :inventory,
      versions: 3, cache_gb: 20, free_gb: 5, eviction: :oldest,
      use_peers: true, serve: true, subnet_only: false, port: 5000
    }
  end

  # Fake cache numbers for the live preview card
  def preview(s) do
    used = 8.1
    prune_files = max(0, 3 - s.versions) * 18 + if(s.cache_gb < used, do: round((used - s.cache_gb) / 0.07), else: 0)
    freed = Float.round(prune_files * 0.07, 1)
    %{used: used, pct: min(100, round(used / s.cache_gb * 100)), prune_files: prune_files, free_after: Float.round(41.0 + freed, 1)}
  end
end
