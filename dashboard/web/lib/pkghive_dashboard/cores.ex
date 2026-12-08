defmodule PkgHiveDashboard.Cores do
  @moduledoc """
  The core nodes this dashboard knows, which one it is controlling, and whether each has approved this
  dashboard's key.

  Trust works like ssh's known_hosts: a core's certificate is pinned the first time a person confirms its
  fingerprint (or when the core we already trust lists it in /peers with that same fingerprint). After
  that every call to it is checked against the pinned certificate.

  Access states for a core: `:approved` (our key is on its list), `:pending` (asked, waiting for its owner),
  `:none` (not asked yet) and `:offline` (could not ask).

  Single mode: one core is active at a time; the whole dashboard shows and controls that one.
  """
  use GenServer
  alias PkgHiveDashboard.{Hive, Identity}
  alias PkgHiveDashboard.Hive.Client

  @poll_ms 4000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "%{active: url | nil, cores: [%{url, name, fp, active?, access}]}"
  def summary, do: GenServer.call(__MODULE__, :summary)

  @doc "Look at a core's certificate without trusting it. {:ok, %{url, fp, der}} | {:error, message}"
  def lookup(url), do: GenServer.call(__MODULE__, {:lookup, url}, 10_000)

  @doc "Pin `der` for `url` and remember the core. Call only after a person saw the fingerprint (or it matched a trusted listing)."
  def trust(url, der, name), do: GenServer.call(__MODULE__, {:trust, url, der, name})

  @doc "Make `url` the core this dashboard shows and controls. Asks for access if it has none."
  def activate(url), do: GenServer.call(__MODULE__, {:activate, url}, 10_000)

  @doc "Ask the active core for access (again)."
  def request_access, do: GenServer.call(__MODULE__, :request_access, 10_000)

  @doc "Forget a core."
  def forget(url), do: GenServer.call(__MODULE__, {:forget, url})

  # ----- server -----

  @impl true
  def init(opts) do
    cfg = Application.get_env(:pkghive_dashboard, :hive, [])
    file = opts[:file] || Path.join(Path.dirname(Identity.path()), "cores.json")
    saved = read(file)

    # The core named in the environment is always known and pinned from its certificate file.
    env_core =
      if cfg[:core_url] && cfg[:core_cert],
        do: [%{url: cfg[:core_url], name: hostname(cfg[:core_url]), der: cfg[:core_cert]}],
        else: []

    cores = Enum.uniq_by(env_core ++ saved.cores, & &1.url)
    active = if cfg[:core_url], do: cfg[:core_url], else: saved.active

    state = %{file: file, cores: cores, active: active, access: %{}, token_url: cfg[:core_url]}
    if state.token_url, do: Application.put_env(:pkghive_dashboard, :hive, Keyword.put(cfg, :token_url, state.token_url))
    if active, do: send(self(), :check)
    {:ok, state}
  end

  @impl true
  def handle_call(:summary, _from, state) do
    cores =
      Enum.map(state.cores, fn c ->
        %{url: c.url, name: c.name, fp: Client.fingerprint(c.der), active?: c.url == state.active,
          access: Map.get(state.access, c.url, :none)}
      end)

    {:reply, %{active: state.active, cores: cores}, state}
  end

  def handle_call({:lookup, url}, _from, state) do
    reply =
      with {:ok, url} <- clean_url(url),
           {:ok, der} <- Client.peek_cert(url) do
        {:ok, %{url: url, der: der, fp: Client.fingerprint(der)}}
      else
        {:error, :not_https} -> {:error, "Cores are reached over https."}
        {:error, msg} when is_binary(msg) -> {:error, msg}
        {:error, reason} -> {:error, "Could not connect: #{inspect(reason)}"}
      end

    {:reply, reply, state}
  end

  def handle_call({:trust, url, der, name}, _from, state) do
    case clean_url(url) do
      {:ok, url} ->
        core = %{url: url, name: name || hostname(url), der: der}
        state = %{state | cores: Enum.uniq_by([core | state.cores], & &1.url)}
        persist(state)
        {:reply, :ok, state}

      error ->
        {:reply, error, state}
    end
  end

  def handle_call({:activate, url}, _from, state) do
    case Enum.find(state.cores, &(&1.url == url)) do
      nil ->
        {:reply, {:error, "Not a core this dashboard trusts yet."}, state}

      core ->
        cfg = Application.get_env(:pkghive_dashboard, :hive, [])
        Application.put_env(:pkghive_dashboard, :hive, cfg |> Keyword.put(:core_url, core.url) |> Keyword.put(:core_cert, core.der))
        sync_signing(state, url)
        state = %{state | active: url}
        persist(state)
        Hive.use_core(url)
        send(self(), :check)
        {:reply, :ok, state}
    end
  end

  def handle_call(:request_access, _from, state) do
    state = enroll(state)
    {:reply, Map.get(state.access, state.active, :none), state}
  end

  def handle_call({:forget, url}, _from, state) do
    state = %{state | cores: Enum.reject(state.cores, &(&1.url == url and url != state.token_url))}
    persist(state)
    {:reply, :ok, state}
  end

  @impl true
  def handle_info(:check, %{active: nil} = state), do: {:noreply, state}

  def handle_info(:check, state) do
    state = check(state)
    # keep asking while the core has not approved us (its owner may take a while)
    if Map.get(state.access, state.active) != :approved, do: Process.send_after(self(), :check, @poll_ms)
    {:noreply, state}
  end

  def handle_info(_, state), do: {:noreply, state}

  # ----- access with the active core -----

  defp check(state) do
    url = state.active

    case Client.access_state(url, Identity.public_hex()) do
      {:ok, "approved"} -> set(state, url, :approved)
      {:ok, "pending"} -> set(state, url, :pending)
      {:ok, "unknown"} -> enroll(state)
      :error -> set(state, url, :offline)
    end
  end

  defp enroll(state) do
    url = state.active

    case Client.request_access(url, Identity.public_hex(), Identity.name()) do
      {:ok, %{"state" => "approved"}} -> set(state, url, :approved)
      {:ok, %{"state" => "pending"}} -> set(state, url, :pending)
      _ -> set(state, url, :offline)
    end
  end

  defp set(state, url, access) do
    if Map.get(state.access, url) != access do
      state = %{state | access: Map.put(state.access, url, access)}
      sync_signing(state, url)
      Hive.refresh()
      state
    else
      state
    end
  end

  # Client signs for exactly the cores that approved us.
  defp sync_signing(state, _url) do
    approved = for {url, :approved} <- state.access, do: url
    Application.put_env(:pkghive_dashboard, :signing_for, approved)
  end

  # ----- file -----

  defp read(file) do
    with {:ok, text} <- File.read(file),
         {:ok, %{"cores" => list} = map} <- Jason.decode(text) do
      cores =
        for %{"url" => url, "cert" => cert} = c <- list,
            {:ok, der} <- [Base.decode64(cert)],
            do: %{url: url, name: c["name"] || hostname(url), der: der}

      %{cores: cores, active: map["active"]}
    else
      _ -> %{cores: [], active: nil}
    end
  end

  defp persist(state) do
    env = state.token_url

    list =
      for c <- state.cores, c.url != env,
          do: %{url: c.url, name: c.name, cert: Base.encode64(c.der)}

    File.mkdir_p!(Path.dirname(state.file))
    File.write!(state.file, Jason.encode!(%{cores: list, active: state.active}))
    File.chmod!(state.file, 0o600)
  rescue
    _ -> :ok
  end

  defp clean_url(url) when is_binary(url) do
    url = url |> String.trim() |> String.trim_trailing("/")

    cond do
      url == "" -> {:error, "Type the core's address, like https://pkghive-node1:5000."}
      String.starts_with?(url, "https://") -> {:ok, url}
      String.contains?(url, "://") -> {:error, :not_https}
      true -> {:ok, "https://" <> url}
    end
  end

  defp hostname(url), do: url |> String.replace(~r{^https?://}, "") |> String.split(":") |> hd()
end
