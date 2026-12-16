import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :food_street, FoodStreet.Repo,
  username: "pancake",
  password: "",
  hostname: "localhost",
  database: "food_street_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

if test_database_url = System.get_env("TEST_DATABASE_URL") do
  config :food_street, FoodStreet.Repo, url: test_database_url
end

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :food_street, FoodStreetWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "qPqYelLQwiv5kUYbUiOuQUhDUypKrGiDdHTGaZTiaBDf6gQx8fqz/L9p1o0ZOaBL",
  server: false

# Không chạy ticker lịch hẹn trong test (gọi Scheduling.run_tick/1 trực tiếp thay vì).
config :food_street, FoodStreet.OrderScheduler, enabled: false

# Giữ debounce đủ ngắn để test webhook quan sát được hành vi mà không chờ 10 giây.
config :food_street, FoodStreet.PancakeMessageDebouncer, debounce_ms: 80

# Pin lãi suất test = 99% (config prod là 200%) để test công thức lãi (interest_test)
# deterministic, không phụ thuộc suất thật ngoài prod.
config :food_street, FoodStreet.Interest,
  annual_rate_percent: 99,
  min_daily_interest: 150,
  accrual_hour: 2

# Không gọi HTTP Panchat thật trong test — định tuyến qua Req.Test stub.
config :food_street, :panchat_req_options, plug: {Req.Test, FoodStreet.Panchat}

# Test bắn vào kênh THỬ (giống dev). Req.Test key theo module nên số kênh không ảnh
# hưởng stub — chỉ để assert URL/mention @all đúng theo config.
config :food_street, :panchat_workspace_id, 5979
config :food_street, :panchat_channel_id, 15_515

# Token bot giả để luồng tự động (relay webhook, báo số dư, mở đợt theo lịch) chạy
# happy-path trong test. Test nào cần "thiếu token" tự xoá env này rồi khôi phục.
config :food_street, :panchat_bot_token, "bot_test_tok"

# Không gọi HTTP Pancake Page thật trong test — định tuyến qua Req.Test stub.
config :food_street, :pancake_req_options, plug: {Req.Test, FoodStreet.PancakePage}

# Không gọi HTTP Gemini thật trong test — định tuyến qua Req.Test stub.
config :food_street, :gemini_req_options, plug: {Req.Test, FoodStreet.Gemini}

# Key giả để `Gemini.enabled?/0` = true trong test (test tự tắt bằng cách xoá nếu cần).
config :food_street, :gemini_api_key, "test_gemini_key"

# Secret webhook Pancake cố định cho test.
config :food_street, :pancake_webhook_secret, "test_webhook_secret"

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime
