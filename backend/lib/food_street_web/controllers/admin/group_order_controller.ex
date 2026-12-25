defmodule FoodStreetWeb.Admin.GroupOrderController do
  use FoodStreetWeb, :controller

  alias FoodStreet.Ordering
  alias FoodStreet.BrowserPush
  alias FoodStreet.Guardian
  alias FoodStreet.PancakePage

  require Logger

  action_fallback FoodStreetWeb.FallbackController

  def index(conn, params) do
    result = Ordering.paginate_group_orders(Map.take(params, ["status", "page", "page_size"]))

    json(conn, %{
      data: Enum.map(result.entries, &shape/1),
      page: result.page,
      page_size: result.page_size,
      total: result.total,
      total_pages: result.total_pages
    })
  end

  def show(conn, %{"id" => id}) do
    case Ordering.get_group_order(id) do
      nil -> {:error, :not_found}
      go -> json(conn, %{data: go |> shape() |> Map.put(:runners, runners(go))})
    end
  end

  def create(conn, params) do
    admin = Guardian.Plug.current_resource(conn)

    with {:ok, go} <- Ordering.create_group_order(params, admin) do
      conn
      |> put_status(:created)
      |> json(%{data: shape(go)})
    end
  end

  defp format_error(:pancake_not_configured), do: "Danh mục chưa cấu hình Pancake."
  defp format_error({:pancake, msg}) when is_binary(msg), do: msg
  defp format_error({:pancake, reason}), do: "Lỗi Pancake: #{inspect(reason)}"

  def update(conn, %{"id" => id} = params) do
    case Ordering.get_group_order(id) do
      nil ->
        {:error, :not_found}

      go ->
        with {:ok, updated} <- Ordering.update_group_order(go, params) do
          json(conn, %{data: shape(updated)})
        end
    end
  end

  @doc """
  Tick tay của admin: đợt đã thanh toán tiền cho NGƯỜI BÁN chưa (issue #10).
  Body `{"paid": true/false}` — true ghi thời điểm tick, false bỏ tick.
  """
  def set_seller_paid(conn, %{"id" => id} = params) do
    case Ordering.get_group_order(id) do
      nil ->
        {:error, :not_found}

      go ->
        with {:ok, updated} <- Ordering.set_seller_paid(go, params["paid"] in [true, "true"]) do
          json(conn, %{data: shape(updated)})
        end
    end
  end

  def delete(conn, %{"id" => id}) do
    case Ordering.get_group_order(id) do
      nil ->
        {:error, :not_found}

      go ->
        with {:ok, _} <- Ordering.delete_group_order(go) do
          BrowserPush.notify(:group_deleted)
          send_resp(conn, :no_content, "")
        end
    end
  end

  def close(conn, %{"id" => id}) do
    admin = Guardian.Plug.current_resource(conn)

    case Ordering.get_group_order(id) do
      nil ->
        {:error, :not_found}

      go ->
        with {:ok, result} <- Ordering.close_group_order(go, admin) do
          BrowserPush.notify(:group_closed, result.group.id)

          # Chốt xong tự bốc ngẫu nhiên người đi lấy đồ theo số đã chọn khi tạo đợt,
          # rồi LƯU lại (runner_user_ids) để tái dùng khi nhà bán báo "xuống lấy hàng".
          runners = Ordering.pick_runners(result.group, result.group.runner_count)
          {:ok, group} = Ordering.set_runners(result.group, runners)
          if runners != [], do: BrowserPush.notify(:runners_picked, {group.id, runners})

          json(conn, %{
            data: %{
              confirmed: result.confirmed,
              group_order: shape(result.group),
              runners: Enum.map(runners, &%{id: &1.id, name: &1.name})
            }
          })
        end
    end
  end

  @doc """
  Mở lại đợt đã chốt (chốt nhầm): hoàn quỹ, đơn về pending, đợt về open.
  """
  def reopen(conn, %{"id" => id}), do: undo_close(conn, id, :reopen)

  @doc "Huỷ hẳn đợt đã chốt: hoàn quỹ, đơn + đợt về cancelled."
  def cancel(conn, %{"id" => id}), do: undo_close(conn, id, :cancel)

  defp undo_close(conn, id, mode) do
    admin = Guardian.Plug.current_resource(conn)

    {fun, event} =
      case mode do
        :reopen -> {&Ordering.reopen_group_order/2, :group_reopened}
        :cancel -> {&Ordering.cancel_group_order/2, :group_cancelled}
      end

    case Ordering.get_group_order(id) do
      nil ->
        {:error, :not_found}

      go ->
        with {:ok, result} <- fun.(go, admin) do
          BrowserPush.notify(event, result.group.id)

          json(conn, %{data: %{refunded: result.refunded, group_order: shape(result.group)}})
        end
    end
  end

  @doc """
  Gửi đơn gộp của đợt cho nhà bán qua Pancake Page (nút bấm thủ công của admin).

  Danh mục của đợt phải cấu hình sẵn Pancake (page_id + conversation_id + token). Đợt
  phải có ít nhất 1 đơn chưa huỷ. Best-effort — trả trạng thái gửi để FE hiển thị.
  """
  def send_to_seller(conn, %{"id" => id}) do
    case Ordering.get_group_order(id) do
      nil ->
        {:error, :not_found}

      go ->
        cond do
          not FoodStreet.Catalog.Category.pancake_configured?(go.category) ->
            conn
            |> put_status(:unprocessable_entity)
            |> json(%{
              error: "pancake_not_configured",
              message:
                "Danh mục \"#{go.category && go.category.name}\" chưa cấu hình Pancake (Page ID / Conversation ID / Token). Vào tab Danh mục để nhập."
            })

          true ->
            send_order_to_seller(conn, go)
        end
    end
  end

  defp send_order_to_seller(conn, go) do
    case Ordering.aggregate_seller_text(go) do
      {:error, :no_orders} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "no_orders", message: "Đợt chưa có đơn nào để gửi nhà bán."})

      {:ok, text} ->
        result =
          case PancakePage.send_order(go.category, text) do
            {:ok, _} ->
              %{sent: true}

            {:error, reason} ->
              Logger.warning("Không gửi được đơn cho nhà bán (đợt #{go.id}): #{inspect(reason)}")
              %{sent: false, error: format_error(reason)}
          end

        json(conn, %{data: result})
    end
  end

  # Người đã được bốc đi lấy đồ — FE dùng để dựng nội dung copy sau khi chốt.
  defp runners(go), do: go |> Ordering.list_runners() |> Enum.map(&%{id: &1.id, name: &1.name})

  # Gắn thông tin user vào từng đơn để admin xem ai đặt gì.
  defp shape(go) do
    orders =
      Enum.map(go.orders || [], fn o ->
        %{
          id: o.id,
          user_id: o.user_id,
          status: o.status,
          total_amount: o.total_amount,
          note: o.note,
          items: o.items,
          user: o.user && %{id: o.user.id, name: o.user.name, email: o.user.email}
        }
      end)

    total =
      Enum.reduce(orders, Decimal.new(0), fn o, acc ->
        if o.status == "cancelled", do: acc, else: Decimal.add(acc, o.total_amount)
      end)

    %{
      id: go.id,
      title: go.title,
      order_date: go.order_date,
      status: go.status,
      note: go.note,
      deadline: go.deadline,
      closed_at: go.closed_at,
      # Tick tay "đã thanh toán người bán" — null = chưa (issue #10)
      seller_paid_at: go.seller_paid_at,
      category: shape_category(go.category),
      orders: orders,
      order_count: length(orders),
      total_amount: total
    }
  end

  # Category kèm cờ `pancake_configured` để FE bật/tắt nút "Gửi đơn cho nhà bán".
  # KHÔNG trả token (bí mật).
  defp shape_category(nil), do: nil

  defp shape_category(%FoodStreet.Catalog.Category{} = c) do
    %{
      id: c.id,
      name: c.name,
      description: c.description,
      active: c.active,
      pancake_configured: FoodStreet.Catalog.Category.pancake_configured?(c)
    }
  end
end
