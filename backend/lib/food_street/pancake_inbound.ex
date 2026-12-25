defmodule FoodStreet.PancakeInbound do
  @moduledoc """
  Xử lý webhook `messaging` từ Pancake Page: khi **nhà bán trả lời**, dùng Gemini
  phân loại ý định tin rồi gửi thông báo Chrome cho đúng người:

  - `OUT_OF_STOCK` (hết món) → những người đã đặt đúng món đó.
  - `READY_FOR_PICKUP` (báo xuống lấy hàng) → nhóm đã bốc đi lấy đồ (runners).
  - `PAYMENT` (báo thanh toán) → admin.
  - `OTHER` / không có đợt hiệu lực / Gemini lỗi → báo chung có phản hồi từ nhà bán.

  Chưa cấu hình `GEMINI_API_KEY` thì bỏ qua phân loại, báo chung (không coi là lỗi).
  `PancakeWebhookController` đưa tin vào bộ debounce trước khi xử lý batch.
  """

  require Logger

  alias FoodStreet.{
    BrowserPush,
    Catalog,
    Repo,
    Ordering,
    Gemini,
    PancakeMessageDebouncer
  }

  alias FoodStreet.PancakeWebhookEvent

  @doc """
  Xử lý 1 payload webhook. Trả `{:ok, :notified}` khi đã báo, `{:skip, reason}` khi bỏ
  qua hợp lệ (không phải tin nhà bán, không map được danh mục, tin trùng, chưa bật
  thông báo Chrome...).
  """
  def handle_messaging(payload) when is_map(payload) do
    with {:ok, ctx} <- prepare_message(payload) do
      handle_messages([ctx])
    end
  end

  def handle_messaging(_), do: {:skip, :invalid_payload}

  @doc "Kiểm tra webhook nhà bán rồi đưa vào bộ debounce theo conversation."
  def enqueue_messaging(payload, debouncer \\ PancakeMessageDebouncer)

  def enqueue_messaging(payload, debouncer) when is_map(payload) do
    with {:ok, ctx} <- prepare_message(payload) do
      case PancakeMessageDebouncer.enqueue(debouncer, ctx) do
        :ok -> {:ok, :queued}
        :duplicate -> {:skip, :duplicate_queued}
      end
    end
  end

  def enqueue_messaging(_, _), do: {:skip, :invalid_payload}

  @doc "Xử lý một batch context đã được debounce theo cùng conversation."
  def handle_messages(messages) when is_list(messages) and messages != [] do
    messages =
      messages
      |> Enum.uniq_by(& &1.message_id)
      |> Enum.filter(&(ensure_not_processed(&1.message_id) == :ok))

    case messages do
      [] ->
        {:skip, :duplicate}

      [first | _] ->
        with %Catalog.Category{} = category <-
               Catalog.get_category_by_conversation_id(first.conversation_id) ||
                 {:skip, :no_category} do
          if BrowserPush.enabled?() do
            {event, subject} = plan_push(category, stack_messages(messages))
            keys = Enum.map(messages, &("seller_message:" <> &1.message_id))
            BrowserPush.notify_once(keys, event, subject)
            Enum.each(messages, &mark_processed(&1.message_id))
            {:ok, :notified}
          else
            {:skip, :push_disabled}
          end
        end
    end
  end

  def handle_messages(_), do: {:skip, :empty_batch}

  # ---- các bước ----

  defp prepare_message(payload) do
    with :ok <- ensure_messaging(payload),
         {:ok, ctx} <- extract(payload),
         :ok <- ensure_seller_reply(ctx) do
      {:ok, ctx}
    end
  end

  defp stack_messages(messages) do
    texts = Enum.map(messages, & &1.text)

    Map.merge(hd(messages), %{
      text: Enum.join(texts, "\n"),
      messages: texts
    })
  end

  defp ensure_messaging(%{"event_type" => "messaging"}), do: :ok
  defp ensure_messaging(_), do: {:skip, :not_messaging}

  # Bóc các trường cần từ payload (JSON -> map key string).
  defp extract(payload) do
    conversation = get_in(payload, ["data", "conversation"]) || %{}
    message = get_in(payload, ["data", "message"]) || %{}

    ctx = %{
      page_id: payload["page_id"],
      conversation_id: conversation["id"],
      conversation_type: conversation["type"],
      message_id: message["id"],
      # Ưu tiên `original_message` (nội dung gốc nhà bán gõ); fallback `message`.
      text: message["original_message"] || message["message"],
      from_id: get_in(message, ["from", "id"]),
      from_name: get_in(message, ["from", "name"])
    }

    if is_binary(ctx.conversation_id) and is_binary(ctx.message_id) do
      {:ok, ctx}
    else
      {:skip, :missing_fields}
    end
  end

  # Chỉ báo tin INBOX, có nội dung, và TỪ NHÀ BÁN (from.id != page_id) — bỏ tin
  # outbound của chính ta để tránh loop.
  defp ensure_seller_reply(%{conversation_type: "INBOX"} = ctx) do
    cond do
      not (is_binary(ctx.text) and String.trim(ctx.text) != "") -> {:skip, :empty_text}
      ctx.from_id == ctx.page_id -> {:skip, :own_message}
      true -> :ok
    end
  end

  defp ensure_seller_reply(_), do: {:skip, :not_inbox}

  # Đã báo tin này chưa (theo message_id)?
  defp ensure_not_processed(message_id) do
    case Repo.get_by(PancakeWebhookEvent, message_id: message_id) do
      nil -> :ok
      _ -> {:skip, :duplicate}
    end
  end

  # Đánh dấu đã báo; đụng unique (redelivery đua nhau) thì bỏ qua im lặng.
  defp mark_processed(message_id) do
    %PancakeWebhookEvent{}
    |> PancakeWebhookEvent.changeset(%{message_id: message_id})
    |> Repo.insert(on_conflict: :nothing, conflict_target: :message_id)
  end

  # Phân loại tin nhà bán rồi hành động theo ý định. Đợt còn hiệu lực gần nhất (mở
  # hoặc đã chốt — nhà bán thường báo sau khi đã chốt/gửi đơn) cần cho
  # OUT_OF_STOCK/READY_FOR_PICKUP; không có đợt thì báo chung.
  defp plan_push(category, ctx) do
    go = Ordering.get_active_group_order_for_category(category.id)

    case classify_intent(category, ctx, go) |> IO.inspect(label: "Gemini Classification") do
      {:ok, %{intent: "OUT_OF_STOCK", items: items}} when not is_nil(go) ->
        case Ordering.users_ordering_items(go, items) do
          [] -> seller_reply(go)
          users -> {:out_of_stock, {go.id, users}}
        end

      {:ok, %{intent: "READY_FOR_PICKUP"}} when not is_nil(go) ->
        case Ordering.list_runners(go) do
          [] -> seller_reply(go)
          runners -> {:pickup_ready, {go.id, runners}}
        end

      {:ok, %{intent: "PAYMENT"}} ->
        {:seller_payment, go && go.id}

      {:error, reason} ->
        Logger.warning("[PancakeInbound] Gemini phân loại lỗi: #{inspect(reason)}")
        seller_reply(go)

      # OTHER, hoặc intent cần đợt mà không có đợt mở → báo chung.
      _ ->
        seller_reply(go)
    end
  end

  # Gọi Gemini nếu đã cấu hình key; chưa cấu hình thì coi như OTHER.
  defp classify_intent(category, ctx, go) do
    if Gemini.enabled?() do
      Gemini.classify(ctx.text, %{
        category_name: category.name,
        item_names: Ordering.item_names_in_group(go),
        messages: Map.get(ctx, :messages, [ctx.text])
      })
    else
      {:ok, %{intent: "OTHER", items: []}}
    end
  end

  defp seller_reply(go), do: {:seller_reply, go && go.id}
end
