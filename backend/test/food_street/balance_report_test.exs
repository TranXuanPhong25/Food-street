defmodule FoodStreet.BalanceReportTest do
  use FoodStreet.DataCase, async: true

  alias FoodStreet.BalanceReport

  # 10:00 UTC = 17:00 giờ VN.
  @at_5pm ~U[2026-07-02 10:00:00Z]
  @before_5pm ~U[2026-07-02 09:00:00Z]

  test "gửi 1 lần lúc 17:00 idempotent trong ngày" do
    assert {:ok, :sent} = BalanceReport.run_tick(@at_5pm)
    # Gọi lại cùng ngày → không gửi nữa.
    assert {:ok, :skipped, :already_sent} = BalanceReport.run_tick(@at_5pm)
  end

  test "chưa tới 17:00 thì bỏ qua" do
    assert {:ok, :skipped, :too_early} = BalanceReport.run_tick(@before_5pm)
  end
end
