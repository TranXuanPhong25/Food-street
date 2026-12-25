defmodule FoodStreet.BalanceReport do
  @moduledoc """
  Báo cập nhật số dư qua Chrome lúc 17:00 (GMT+7).

  `run_tick/1` được `FoodStreet.OrderScheduler` gọi định kỳ. Chống gửi trùng trong
  ngày bằng `job_runs` (key "balance_report"). Giờ tính theo giờ VN (UTC+7, không DST).
  """
  alias FoodStreet.{BrowserPush, Scheduling}

  @job "balance_report"
  @report_hour 17
  @vn_offset_seconds 7 * 3600

  @doc """
  Một nhịp: nếu đã tới 17:00 (VN) và hôm nay chưa báo thì gửi thông báo Chrome.
  Trả `{:ok, :sent}` | `{:ok, :skipped, reason}`.
  """
  def run_tick(now_utc \\ DateTime.utc_now()) do
    {vn_date, vn_time} = vn_now(now_utc)

    cond do
      vn_time.hour < @report_hour ->
        {:ok, :skipped, :too_early}

      Scheduling.job_ran_on(@job) == vn_date ->
        {:ok, :skipped, :already_sent}

      true ->
        BrowserPush.notify_once(["balance_report:#{vn_date}"], :balance_report)
        Scheduling.mark_job_ran(@job, vn_date)
        {:ok, :sent}
    end
  end

  defp vn_now(now_utc) do
    vn = DateTime.add(now_utc, @vn_offset_seconds, :second)
    {DateTime.to_date(vn), DateTime.to_time(vn)}
  end
end
