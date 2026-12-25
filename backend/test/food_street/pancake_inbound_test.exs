defmodule FoodStreet.PancakeInboundTest do
  # async: false — bật thông báo Chrome qua Application env (toàn cục).
  use FoodStreet.DataCase, async: false

  alias FoodStreet.{
    PancakeInbound,
    PancakeMessageDebouncer,
    PancakeWebhookEvent,
    Catalog,
    Accounts,
    Ordering
  }

  setup do
    # Bật thông báo Chrome nhưng chưa ai đăng ký nên không gọi Firebase.
    Application.put_env(:food_street, :firebase_push, "{}")
    on_exit(fn -> Application.delete_env(:food_street, :firebase_push) end)
  end

  # ---- helpers ----

  defp make_category(attrs \\ %{}) do
    {:ok, cat} =
      Catalog.create_category(
        Map.merge(
          %{
            name: "Ăn sáng",
            pancake_page_id: "p1",
            pancake_conversation_id: "conv1",
            pancake_page_access_token: "ptok"
          },
          attrs
        )
      )

    cat
  end

  defp make_admin(username) do
    {:ok, admin} =
      Accounts.create_user(%{
        name: "Admin #{username}",
        username: username,
        email: "#{username}@example.com",
        password: "password123",
        role: "admin"
      })

    admin
  end

  # Stub Gemini trả về envelope generateContent với `map` (intent/items) là JSON.
  defp stub_gemini!(map) do
    Req.Test.stub(FoodStreet.Gemini, fn conn ->
      Req.Test.json(conn, %{
        "candidates" => [%{"content" => %{"parts" => [%{"text" => Jason.encode!(map)}]}}]
      })
    end)
  end

  # Mặc định OTHER → báo chung có phản hồi.
  defp stub_gemini_other!, do: stub_gemini!(%{"intent" => "OTHER", "items" => []})

  defp make_user(username) do
    {:ok, u} =
      Accounts.create_user(%{
        name: username,
        username: username,
        email: "#{username}@example.com",
        password: "password123",
        role: "user"
      })

    u
  end

  # Đợt đang mở của `cat` + 1 món tên `item_name`. Trả {group_order, menu_item}.
  defp open_group_with_item(cat, admin, item_name) do
    {:ok, mi} =
      Catalog.create_menu_item(%{
        name: item_name,
        price: "20000",
        category_id: cat.id,
        available: true
      })

    {:ok, go} =
      Ordering.create_group_order(
        %{"title" => "Sáng", "order_date" => "2026-07-02", "category_id" => cat.id},
        admin
      )

    {go, mi}
  end

  defp order_item(user, go, mi, qty \\ 1) do
    {:ok, _} =
      Ordering.place_order_in_group(user, go.id, %{
        "items" => [%{"menu_item_id" => mi.id, "quantity" => qty}]
      })
  end

  # Payload webhook messaging từ nhà bán (INBOX, from != page).
  defp inbox_payload(overrides \\ %{}) do
    msg =
      Map.merge(
        %{
          "id" => "msg1",
          "message" => "hết xôi rồi",
          "original_message" => "hết xôi rồi",
          "from" => %{"id" => "cust1"}
        },
        overrides[:message] || %{}
      )

    conv = Map.merge(%{"id" => "conv1", "type" => "INBOX"}, overrides[:conversation] || %{})

    %{
      "event_type" => Map.get(overrides, :event_type, "messaging"),
      "page_id" => "p1",
      "data" => %{"conversation" => conv, "message" => msg}
    }
  end

  describe "handle_messaging/1 — báo tin nhà bán" do
    test "dedup: cùng message_id chỉ báo 1 lần" do
      make_category()
      stub_gemini_other!()

      assert {:ok, :notified} = PancakeInbound.handle_messaging(inbox_payload())
      assert {:skip, :duplicate} = PancakeInbound.handle_messaging(inbox_payload())
    end

    test "ưu tiên original_message thay vì message khi phân loại" do
      make_category()
      test_pid = self()

      Req.Test.stub(FoodStreet.Gemini, fn conn ->
        {:ok, raw, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:gemini_req, raw})
        Req.Test.json(conn, %{"candidates" => []})
      end)

      payload =
        inbox_payload(%{
          message: %{"message" => "bản rút gọn", "original_message" => "nội dung gốc đầy đủ"}
        })

      # Gemini trả response lạ vẫn báo chung, không mất tin.
      assert {:ok, :notified} = PancakeInbound.handle_messaging(payload)
      assert_received {:gemini_req, raw}
      assert raw =~ "nội dung gốc đầy đủ"
      refute raw =~ "bản rút gọn"
    end
  end

  describe "handle_messaging/1 — bỏ qua" do
    test "tin của chính page (outbound của ta) → :own_message" do
      make_category()
      make_admin("admina")

      payload = inbox_payload(%{message: %{"from" => %{"id" => "p1"}}})
      assert {:skip, :own_message} = PancakeInbound.handle_messaging(payload)
    end

    test "không phải INBOX (COMMENT) → :not_inbox" do
      make_category()
      payload = inbox_payload(%{conversation: %{"type" => "COMMENT"}})
      assert {:skip, :not_inbox} = PancakeInbound.handle_messaging(payload)
    end

    test "conversation không map được danh mục → :no_category" do
      make_category(%{pancake_conversation_id: "khac"})
      make_admin("admina")

      assert {:skip, :no_category} = PancakeInbound.handle_messaging(inbox_payload())
    end

    test "event_type khác messaging → :not_messaging" do
      assert {:skip, :not_messaging} =
               PancakeInbound.handle_messaging(inbox_payload(%{event_type: "post"}))
    end

    test "text rỗng → :empty_text" do
      make_category()
      payload = inbox_payload(%{message: %{"message" => "   ", "original_message" => "   "}})
      assert {:skip, :empty_text} = PancakeInbound.handle_messaging(payload)
    end
  end

  describe "enqueue_messaging/2 — debounce context" do
    test "gom các tin liên tiếp rồi chỉ gọi Gemini một lần" do
      Req.Test.set_req_test_to_shared()
      cat = make_category()
      admin = make_admin("admina")
      {go, mi} = open_group_with_item(cat, admin, "Xôi")
      eater = make_user("annie")
      order_item(eater, go, mi)

      test_pid = self()

      Req.Test.stub(FoodStreet.Gemini, fn conn ->
        {:ok, raw, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:gemini_req, Jason.decode!(raw)})

        Req.Test.json(conn, %{
          "candidates" => [
            %{
              "content" => %{
                "parts" => [
                  %{"text" => Jason.encode!(%{"intent" => "OUT_OF_STOCK", "items" => ["Xôi"]})}
                ]
              }
            }
          ]
        })
      end)

      task_supervisor = start_supervised!(Task.Supervisor)

      debouncer =
        start_supervised!(
          {PancakeMessageDebouncer,
           name: nil,
           debounce_ms: 20,
           task_supervisor: task_supervisor,
           handler: {PancakeInbound, :handle_messages, []}}
        )

      first =
        inbox_payload(%{
          message: %{"id" => "msg-1", "message" => "hết", "original_message" => "hết"}
        })

      second =
        inbox_payload(%{
          message: %{
            "id" => "msg-2",
            "message" => "xôi nhé",
            "original_message" => "xôi nhé"
          }
        })

      assert {:ok, :queued} = PancakeInbound.enqueue_messaging(first, debouncer)
      assert {:ok, :queued} = PancakeInbound.enqueue_messaging(second, debouncer)

      assert_receive {:gemini_req, body}, 200
      prompt = get_in(body, ["contents", Access.at(0), "parts", Access.at(0), "text"])
      assert prompt =~ "1. hết"
      assert prompt =~ "2. xôi nhé"

      refute_receive {:gemini_req, _}, 30
      assert_processed(["msg-1", "msg-2"])
    end
  end

  defp assert_processed(message_ids, attempts \\ 20)

  defp assert_processed(_message_ids, 0), do: flunk("webhook batch did not finish")

  defp assert_processed(message_ids, attempts) do
    if Enum.all?(message_ids, &Repo.get_by(PancakeWebhookEvent, message_id: &1)) do
      :ok
    else
      Process.sleep(10)
      assert_processed(message_ids, attempts - 1)
    end
  end
end
