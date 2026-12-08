import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/pkghive_dashboard start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :pkghive_dashboard, PkgHiveDashboardWeb.Endpoint, server: true
end

config :pkghive_dashboard, PkgHiveDashboardWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :pkghive_dashboard, PkgHiveDashboardWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/pkghive_dashboard_web/router\.ex$"E,
        ~r"lib/pkghive_dashboard_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"
  port = System.get_env("PORT", "4000")


  config :pkghive_dashboard, PkgHiveDashboardWeb.Endpoint,
    url: [host: host, port: String.to_integer(System.get_env("PHX_URL_PORT", port)), scheme: System.get_env("PHX_SCHEME", "http")],
    # Websocket origins: the public name (PHX_HOST), PHX_ORIGINS, localhost and IP addresses (see PkgHiveDashboardWeb.Origin)
    check_origin: {PkgHiveDashboardWeb.Origin, :allowed?, []},
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :pkghive_dashboard, PkgHiveDashboardWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :pkghive_dashboard, PkgHiveDashboardWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end

# Where the dashboard reads the hive from. Without PKGHIVE_CORE_URL it shows demo data.
# Point it at any core node, e.g. https://pkghive-node1:5000
#
# Controlling the node (fetch, prune, change settings) needs two more things:
#   PKGHIVE_CORE_CERT        the core node's certificate (PEM), so the dashboard trusts exactly that node
#   PKGHIVE_CORE_TOKEN_FILE  the node's control token (or PKGHIVE_CORE_TOKEN); under systemd the packaged
#                            service passes it as a credential, found automatically
if config_env() != :test do
  read_file = fn path ->
    with p when is_binary(p) <- path, {:ok, text} <- File.read(p) do
      String.trim(text)
    else
      _ -> nil
    end
  end

  cert_der =
    with path when is_binary(path) <- System.get_env("PKGHIVE_CORE_CERT"),
         {:ok, pem} <- File.read(path),
         [{:Certificate, der, :not_encrypted} | _] <- :public_key.pem_decode(pem) do
      der
    else
      _ -> nil
    end

  token_file =
    System.get_env("PKGHIVE_CORE_TOKEN_FILE") ||
      (if dir = System.get_env("CREDENTIALS_DIRECTORY"), do: Path.join(dir, "control-token"))

  config :pkghive_dashboard, :hive,
    core_url: System.get_env("PKGHIVE_CORE_URL"),
    core_cert: cert_der,
    core_token: System.get_env("PKGHIVE_CORE_TOKEN") || read_file.(token_file),
    allow_plain_control: System.get_env("PKGHIVE_ALLOW_PLAIN_CONTROL") == "1",
    name: System.get_env("PKGHIVE_HIVE_NAME", "Your hive"),
    poll_ms: String.to_integer(System.get_env("PKGHIVE_POLL_MS", "5000"))

  # This dashboard's own ed25519 key (its identity to cores) and the name cores show for it.
  # Default: $STATE_DIRECTORY/dashboard-key (systemd) or ~/.local/state/pkghive-dashboard/dashboard-key
  if path = System.get_env("PKGHIVE_DASHBOARD_KEY"), do: config(:pkghive_dashboard, :identity_path, path)
  if name = System.get_env("PKGHIVE_DASHBOARD_NAME"), do: config(:pkghive_dashboard, :dashboard_name, name)
end
