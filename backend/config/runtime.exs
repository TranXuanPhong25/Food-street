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
#     PHX_SERVER=true bin/food_street start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :food_street, FoodStreetWeb.Endpoint, server: true
end

config :food_street, FoodStreetWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4003"))]

# Link gốc của frontend trong lời mời gửi vào Panchat (override khi deploy).
if frontend_url = System.get_env("FRONTEND_URL") do
  config :food_street, :frontend_url, frontend_url
end

if config_env() != :test do
  credential = System.get_env("FCM_SERVICE_ACCOUNT_JSON", "") |> String.trim()

  if credential != "" do
    config :food_street, :firebase_push, credential
  end
end

if cors_origins = System.get_env("CORS_ORIGINS") do
  origins =
    cors_origins |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

  unless Enum.all?(origins, fn origin ->
           uri = URI.parse(origin)

           uri.scheme in ["http", "https"] and is_binary(uri.host) and uri.host != "" and
             is_nil(uri.path) and is_nil(uri.userinfo) and is_nil(uri.query) and
             is_nil(uri.fragment)
         end) do
    raise "CORS_ORIGINS must contain exact HTTP(S) origins without paths"
  end

  config :food_street, :cors_origins, origins
end

if config_env() != :test do
  if System.get_env("RUN_ORDER_SCHEDULER") in ~w(false 0) do
    config :food_street, FoodStreet.OrderScheduler, enabled: false
  end

  with guardian_secret when is_binary(guardian_secret) and guardian_secret != "" <-
         System.get_env("GUARDIAN_SECRET_KEY") do
    config :food_street, FoodStreet.Guardian, secret_key: guardian_secret
  end

  # Postgrex's ssl: true verifies the server with the OS trust store and hostname.
  # Neon URLs use libpq's sslmode parameter, which does not enable TLS in Postgrex.
  if database_url = System.get_env("DATABASE_URL") do
    uri = URI.parse(database_url)
    sslmode = URI.decode_query(uri.query || "")["sslmode"]

    config :food_street, FoodStreet.Repo,
      url: database_url,
      ssl:
        String.ends_with?(uri.host || "", ".neon.tech") or
          sslmode in ~w(require verify-ca verify-full),
      show_sensitive_data_on_connection_error: false
  end
end

# Secret bảo vệ webhook Pancake Page (nhúng trong URL webhook đăng ký với Pancake).
if webhook_secret = System.get_env("PANCAKE_WEBHOOK_SECRET") do
  config :food_street, :pancake_webhook_secret, webhook_secret
end

# Key Gemini để phân loại tin phản hồi nhà bán (hết món / lấy hàng / thanh toán).
# Chưa đặt thì PancakeInbound relay nguyên văn như cũ (không phân loại). Lấy key
# dạng `AIza…` từ Google AI Studio — KHÔNG commit vào repo.
if gemini_api_key = System.get_env("GEMINI_API_KEY") do
  config :food_street, :gemini_api_key, gemini_api_key
end

# Override model Gemini (mặc định gemini-2.5-flash-lite) khi cần.
config :food_street, :gemini_model, "gemini-3.1-flash-lite"

# Token của tài khoản BOT Panchat — dùng cho các tin TỰ ĐỘNG (relay webhook nhà bán,
# báo số dư quỹ, mở đợt theo lịch). Chưa đặt thì các luồng này bỏ qua (best-effort).
# KHÔNG commit token vào repo.
if panchat_bot_token = System.get_env("PANCHAT_BOT_TOKEN") do
  config :food_street, :panchat_bot_token, panchat_bot_token
end

# Override kênh Panchat đích qua env khi cần (mặc định 4/11813 ở config.exs).
if ws = System.get_env("PANCHAT_WORKSPACE_ID") do
  config :food_street, :panchat_workspace_id, String.to_integer(ws)
end

if ch = System.get_env("PANCHAT_CHANNEL_ID") do
  config :food_street, :panchat_channel_id, String.to_integer(ch)
end

if config_env() == :prod do
  System.fetch_env!("DATABASE_URL")

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :food_street, FoodStreet.Repo,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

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

  host = System.get_env("PHX_HOST") || System.get_env("RENDER_EXTERNAL_HOSTNAME") || "example.com"

  config :food_street, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :food_street, FoodStreetWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :food_street, FoodStreetWeb.Endpoint,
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
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :food_street, FoodStreetWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
