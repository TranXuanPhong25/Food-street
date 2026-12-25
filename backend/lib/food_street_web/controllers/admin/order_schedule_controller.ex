defmodule FoodStreetWeb.Admin.OrderScheduleController do
  @moduledoc "Admin cấu hình lịch hẹn tự động mở đợt đặt món hằng ngày (dùng chung)."
  use FoodStreetWeb, :controller

  alias FoodStreet.Scheduling

  action_fallback FoodStreetWeb.FallbackController

  def show(conn, _params) do
    json(conn, %{data: shape(Scheduling.get_schedule())})
  end

  def update(conn, params) do
    enabled? = truthy(params["enabled"])
    owner_id = params["owner_id"]

    if enabled? and (is_nil(owner_id) or owner_id == "") do
      error(conn, "owner_required", "Hãy chọn admin đứng tên trước khi bật lịch.")
    else
      with {:ok, schedule} <- Scheduling.upsert_schedule(params) do
        json(conn, %{data: shape(schedule)})
      end
    end
  end

  defp shape(schedule) do
    %{
      id: schedule.id,
      enabled: schedule.enabled,
      owner_id: schedule.owner_id,
      category_id: schedule.category_id,
      title: schedule.title,
      note: schedule.note,
      weekdays: schedule.weekdays || [],
      create_time: schedule.create_time,
      deadline_time: schedule.deadline_time,
      runner_count: schedule.runner_count,
      last_run_on: schedule.last_run_on
    }
  end

  defp truthy(true), do: true
  defp truthy("1"), do: true
  defp truthy("true"), do: true
  defp truthy(_), do: false

  defp error(conn, code, message) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: code, message: message})
  end
end
