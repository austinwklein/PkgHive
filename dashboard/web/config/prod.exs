import Config

# No force_ssl: this is a LAN tool served over plain HTTP, or behind a reverse proxy that does TLS.
# (force_ssl is compile-time and would redirect every http:// visit to an https:// address nothing serves.)

# Do not print debug messages in production
config :logger, level: :info

# Runtime production configuration, including reading
# of environment variables, is done on config/runtime.exs.
