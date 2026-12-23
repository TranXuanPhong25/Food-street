defmodule FoodStreetWeb.BrowserPushControllerTest do
  use FoodStreetWeb.ConnCase, async: false

  alias FoodStreet.{
    Accounts,
    BalanceReport,
    BrowserPush,
    Catalog,
    Guardian,
    Ordering,
    PancakeInbound,
    Repo
  }

  alias FoodStreet.BrowserPush.{Firebase, Subscription}

  @project "food-street-test"
  @email "sender@food-street-test.iam.gserviceaccount.com"
  @registration "test-fcm-token"

  test "requires authentication for status, subscribe and unsubscribe", %{conn: conn} do
    assert conn |> get(~p"/api/browser_push") |> response(401)
    assert conn |> post(~p"/api/browser_push", %{fcm_token: @registration}) |> response(401)
    assert conn |> delete(~p"/api/browser_push", %{fcm_token: @registration}) |> response(401)
  end

  test "does not accept subscriptions without credentials" do
    conn = authenticated(user!("browser_a"))
    assert %{"enabled" => false} = conn |> get(~p"/api/browser_push") |> json_response(200)
    assert conn |> post(~p"/api/browser_push", %{fcm_token: @registration}) |> response(503)
    refute Repo.get(Subscription, @registration)
  end

  test "validates tokens and keeps removal scoped to the subscribed account" do
    put_env(:firebase_push, "unused")
    owner = user!("browser_a")
    conn = authenticated(owner)
    assert %{"enabled" => true} = conn |> get(~p"/api/browser_push") |> json_response(200)
    assert conn |> post(~p"/api/browser_push", %{fcm_token: ["not-a-string"]}) |> response(422)
    assert conn |> post(~p"/api/browser_push", %{fcm_token: "bad token"}) |> response(422)

    params = %{fcm_token: @registration}
    assert conn |> post(~p"/api/browser_push", params) |> response(204)
    assert conn |> post(~p"/api/browser_push", params) |> response(204)

    assert user!("browser_b")
           |> authenticated()
           |> delete(~p"/api/browser_push", params)
           |> response(204)

    assert Repo.get!(Subscription, @registration).user_id == owner.id
    assert conn |> delete(~p"/api/browser_push", params) |> response(204)
    refute Repo.get(Subscription, @registration)
  end

  test "a new open round signs an OAuth assertion and sends a Chrome notification only to opted-in active accounts" do
    key = stub_firebase!()

    admin = user!("browser_admin", role: "admin")
    recipient = user!("browser_a")
    inactive = user!("browser_b", active: false)
    _opted_out = user!("browser_c")
    assert {:ok, _} = BrowserPush.subscribe(recipient.id, @registration)
    assert {:ok, _} = BrowserPush.subscribe(inactive.id, "inactive-test-token")
    {:ok, category} = Catalog.create_category(%{name: "Breakfast"})

    assert {:ok, order} =
             Ordering.create_group_order(
               %{title: "Breakfast", order_date: ~D[2026-12-10], category_id: category.id},
               admin
             )

    assert_receive {:firebase_request, "oauth2.googleapis.com", "/token", _, form}, 2_000

    assert %{
             "grant_type" => "urn:ietf:params:oauth:grant-type:jwt-bearer",
             "assertion" => assertion
           } = URI.decode_query(form)

    assert {true, %JOSE.JWT{fields: claims}, _} =
             JOSE.JWT.verify_strict(JOSE.JWK.to_public(key), ["RS256"], assertion)

    assert %{
             "iss" => @email,
             "scope" => "https://www.googleapis.com/auth/firebase.messaging",
             "aud" => "https://oauth2.googleapis.com/token"
           } = claims

    assert claims["exp"] - claims["iat"] == 3600

    assert_receive {:firebase_request, "fcm.googleapis.com", path, headers, body}, 2_000
    assert path == "/v1/projects/#{@project}/messages:send"
    assert {"authorization", "Bearer temporary-test-access-token"} in headers
    destination = "/app?group=#{order.id}"
    recipient_id = recipient.id

    assert %{
             "message" => %{
               "token" => @registration,
               "data" => %{
                 "destination" => ^destination,
                 "recipient_id" => ^recipient_id,
                 "title" => "Có đợt đặt món mới"
               },
               "webpush" => %{"headers" => %{"TTL" => "3600", "Urgency" => "high"}}
             }
           } = Jason.decode!(body)

    refute_receive {:firebase_request, _, _, _, _}
  end

  test "closing and reopening a round keeps Panchat and sends separate Chrome notifications" do
    admin = user!("browser_admin", role: "admin")
    member = user!("browser_a")
    {:ok, category} = Catalog.create_category(%{name: "Breakfast"})

    {:ok, order} =
      Ordering.create_group_order(
        %{title: "Breakfast", order_date: ~D[2026-12-10], category_id: category.id},
        admin
      )

    assert {:ok, _} = BrowserPush.subscribe(member.id, @registration)
    stub_firebase!()
    stub_panchat!()
    conn = authenticated(admin)
    destination = "/app?group=#{order.id}"

    assert %{"panchat" => %{"sent" => true}} =
             conn |> post(~p"/api/admin/group_orders/#{order.id}/close") |> json_response(200)

    closed = assert_push(@registration, "Đợt đặt món đã chốt", destination)

    assert %{"panchat" => %{"sent" => true}} =
             conn |> post(~p"/api/admin/group_orders/#{order.id}/reopen") |> json_response(200)

    reopened = assert_push(@registration, "Đợt đặt món đã mở lại", destination)
    refute reopened["notification_id"] == closed["notification_id"]

    assert conn |> post(~p"/api/admin/group_orders/#{order.id}/close") |> response(200)
    closed_again = assert_push(@registration, "Đợt đặt món đã chốt", destination)
    refute closed_again["notification_id"] == closed["notification_id"]

    assert conn |> post(~p"/api/admin/group_orders/#{order.id}/cancel") |> response(200)
    assert_push(@registration, "Đợt đặt món đã huỷ", destination)

    assert conn |> delete(~p"/api/admin/group_orders/#{order.id}") |> response(204)
    assert_push(@registration, "Đợt đặt món đã xoá", "/app")
  end

  test "external purchases notify only the charged user and omit details from the payload" do
    admin = user!("browser_admin", role: "admin")
    buyer = user!("browser_a")
    outsider = user!("browser_b")
    assert {:ok, _} = BrowserPush.subscribe(buyer.id, @registration)
    assert {:ok, _} = BrowserPush.subscribe(outsider.id, "other-test-token")
    stub_firebase!()
    stub_panchat!()

    assert %{"panchat" => %{"sent" => true}} =
             admin
             |> authenticated()
             |> post(~p"/api/admin/external_purchases", %{
               description: "Private receipt name",
               total_amount: "42000",
               shares: [%{user_id: buyer.id, amount: "42000"}]
             })
             |> json_response(201)

    data = assert_push(@registration, "Có khoản chia tiền mua ngoài", "/app?tab=fund")
    refute Jason.encode!(data) =~ "Private receipt name"
    refute Jason.encode!(data) =~ "42000"
    refute_receive {:firebase_request, "fcm.googleapis.com", _, _, _}
  end

  test "the runner assignment is sent only to the chosen runner alongside the closing notice" do
    admin = user!("browser_admin", role: "admin")
    runner = user!("browser_a")
    member = user!("browser_b")
    assert {:ok, _} = BrowserPush.subscribe(runner.id, @registration)
    assert {:ok, _} = BrowserPush.subscribe(member.id, "other-test-token")
    {:ok, category} = Catalog.create_category(%{name: "Breakfast"})

    {:ok, item} =
      Catalog.create_menu_item(%{name: "Xôi", price: "20000", category_id: category.id})

    {:ok, order} =
      Ordering.create_group_order(
        %{
          title: "Breakfast",
          order_date: ~D[2026-12-10],
          category_id: category.id,
          runner_count: 1
        },
        admin
      )

    {:ok, _} =
      Ordering.place_order_in_group(runner, order.id, %{
        "items" => [%{"menu_item_id" => item.id, "quantity" => 1}]
      })

    stub_firebase!()
    stub_panchat!()

    assert %{"runners_panchat" => %{"sent" => true}} =
             admin
             |> authenticated()
             |> post(~p"/api/admin/group_orders/#{order.id}/close")
             |> json_response(200)

    deliveries =
      for _ <- 1..3 do
        assert_receive {:firebase_request, "fcm.googleapis.com", _, _, raw}, 2_000

        assert %{"message" => %{"token" => token, "data" => %{"title" => title}}} =
                 Jason.decode!(raw)

        {token, title}
      end

    assert Enum.sort(deliveries) ==
             Enum.sort([
               {@registration, "Bạn được chọn đi lấy đồ"},
               {@registration, "Đợt đặt món đã chốt"},
               {"other-test-token", "Đợt đặt món đã chốt"}
             ])

    refute_receive {:firebase_request, "fcm.googleapis.com", _, _, _}
  end

  test "seller payment notifies only opted-in admins and duplicate webhooks don't send again" do
    admin = user!("browser_admin", role: "admin")
    member = user!("browser_a")
    assert {:ok, _} = BrowserPush.subscribe(admin.id, @registration)
    assert {:ok, _} = BrowserPush.subscribe(member.id, "other-test-token")

    assert {:ok, category} =
             Catalog.create_category(%{
               name: "Breakfast",
               pancake_page_id: "p1",
               pancake_conversation_id: "conv1",
               pancake_page_access_token: "test-page-token"
             })

    {:ok, order} =
      Ordering.create_group_order(
        %{
          title: "Breakfast",
          order_date: ~D[2026-12-10],
          category_id: category.id
        },
        admin
      )

    group_id = order.id

    stub_firebase!()
    stub_panchat!()
    stub_intent!("PAYMENT")
    payload = seller_message("msg1", "Seller bank details")

    assert {:ok, :relayed} = PancakeInbound.handle_messaging(payload)

    data =
      assert_push(@registration, "Nhà bán nhắc thanh toán", "/admin?tab=groups&group=#{group_id}")

    assert data["recipient_id"] == admin.id
    refute Jason.encode!(data) =~ "Seller bank details"
    assert {:skip, :duplicate} = PancakeInbound.handle_messaging(payload)
    refute_receive {:firebase_request, "fcm.googleapis.com", _, _, _}

    stub_intent!("OTHER")

    assert {:ok, :relayed} =
             PancakeInbound.handle_messaging(seller_message("msg2", "Seller chat contents"))

    deliveries =
      for _ <- 1..2 do
        assert_receive {:firebase_request, "fcm.googleapis.com", _, _, raw}, 2_000

        assert %{
                 "message" => %{
                   "token" => token,
                   "data" => %{"title" => "Có phản hồi từ nhà bán", "destination" => destination}
                 }
               } =
                 Jason.decode!(raw)

        refute raw =~ "Seller chat contents"
        assert destination == "/app?group=#{group_id}"
        token
      end

    assert Enum.sort(deliveries) == Enum.sort([@registration, "other-test-token"])
  end

  test "stock and pickup alerts follow who ordered the item and who was picked" do
    admin = user!("browser_admin", role: "admin")
    buyer = user!("browser_a")
    runner = user!("browser_b")
    assert {:ok, _} = BrowserPush.subscribe(buyer.id, @registration)
    assert {:ok, _} = BrowserPush.subscribe(runner.id, "runner-test-token")

    {:ok, category} =
      Catalog.create_category(%{
        name: "Breakfast",
        pancake_page_id: "p1",
        pancake_conversation_id: "conv1",
        pancake_page_access_token: "test-page-token"
      })

    {:ok, item} =
      Catalog.create_menu_item(%{name: "Xôi", price: "20000", category_id: category.id})

    {:ok, order} =
      Ordering.create_group_order(
        %{title: "Breakfast", order_date: ~D[2026-12-10], category_id: category.id},
        admin
      )

    {:ok, _} =
      Ordering.place_order_in_group(buyer, order.id, %{
        "items" => [%{"menu_item_id" => item.id, "quantity" => 1}]
      })

    {:ok, _} = Ordering.set_runners(order, [runner])
    stub_firebase!()
    stub_panchat!()
    destination = "/app?group=#{order.id}"

    stub_intent!("OUT_OF_STOCK", ["Xôi"])
    assert {:ok, :relayed} = PancakeInbound.handle_messaging(seller_message("stock1", "Hết xôi"))
    assert_push(@registration, "Món bạn đặt đã hết", destination)
    refute_receive {:firebase_request, "fcm.googleapis.com", _, _, _}

    stub_intent!("READY_FOR_PICKUP")

    assert {:ok, :relayed} =
             PancakeInbound.handle_messaging(seller_message("ready1", "Xuống lấy hàng"))

    assert_push("runner-test-token", "Đồ ăn đã sẵn sàng để lấy", destination)
    refute_receive {:firebase_request, "fcm.googleapis.com", _, _, _}
  end

  test "daily balance report links to personal fund and a second job tick does not notify again" do
    member = user!("browser_a")
    assert {:ok, _} = BrowserPush.subscribe(member.id, @registration)
    stub_firebase!()
    stub_panchat!()
    tick = ~U[2026-12-10 10:00:00Z]

    assert {:ok, :sent} = BalanceReport.run_tick(tick)
    assert_push(@registration, "Báo số dư quỹ hằng ngày", "/app?tab=fund")
    assert {:ok, :skipped, :already_sent} = BalanceReport.run_tick(tick)
    refute_receive {:firebase_request, "fcm.googleapis.com", _, _, _}
  end

  test "seller reply pushes before a rejected Panchat send and does not push again on retry" do
    member = user!("browser_a")
    assert {:ok, _} = BrowserPush.subscribe(member.id, @registration)
    {:ok, _} = Catalog.create_category(%{name: "Breakfast", pancake_conversation_id: "conv1"})
    stub_firebase!()
    stub_intent!("OTHER")
    stub_panchat!(422)
    payload = seller_message("msg-panchat-fails", "Seller reply")

    assert {:error, {:panchat, "http_422"}} = PancakeInbound.handle_messaging(payload)
    assert_receive {:delivery_attempt, first}
    assert_receive {:delivery_attempt, second}
    assert [first, second] == [:firebase, :panchat]
    assert_push(@registration, "Có phản hồi từ nhà bán", "/app")

    stub_panchat!()
    assert {:ok, :relayed} = PancakeInbound.handle_messaging(payload)
    assert_receive {:delivery_attempt, :panchat}
    refute_receive {:delivery_attempt, :firebase}
    assert {:skip, :duplicate} = PancakeInbound.handle_messaging(payload)
  end

  test "seller reply still pushes when the Panchat bot token is missing" do
    member = user!("browser_a")
    assert {:ok, _} = BrowserPush.subscribe(member.id, @registration)
    {:ok, _} = Catalog.create_category(%{name: "Breakfast", pancake_conversation_id: "conv1"})
    put_env(:panchat_bot_token, nil)
    stub_firebase!()
    stub_intent!("OTHER")

    assert {:error, :no_bot_token} =
             PancakeInbound.handle_messaging(seller_message("msg-no-bot", "Seller reply"))

    assert_push(@registration, "Có phản hồi từ nhà bán", "/app")
  end

  test "balance report pushes before Panchat and only Panchat retries on failed ticks" do
    member = user!("browser_a")
    assert {:ok, _} = BrowserPush.subscribe(member.id, @registration)
    stub_firebase!()
    stub_panchat!(422)
    tick = ~U[2026-12-10 10:00:00Z]

    assert {:error, {:panchat, "http_422"}} = BalanceReport.run_tick(tick)
    assert_receive {:delivery_attempt, first}
    assert_receive {:delivery_attempt, second}
    assert [first, second] == [:firebase, :panchat]
    assert_push(@registration, "Báo số dư quỹ hằng ngày", "/app?tab=fund")

    assert {:error, {:panchat, "http_422"}} = BalanceReport.run_tick(tick)
    assert_receive {:delivery_attempt, :panchat}

    stub_panchat!()
    assert {:ok, :sent} = BalanceReport.run_tick(tick)
    assert_receive {:delivery_attempt, :panchat}
    refute_receive {:delivery_attempt, :firebase}
  end

  test "Firebase rejection does not prevent the subsequent Panchat send" do
    member = user!("browser_a")
    assert {:ok, _} = BrowserPush.subscribe(member.id, @registration)
    stub_firebase!(400)
    stub_panchat!()

    assert {:ok, :sent} = BalanceReport.run_tick(~U[2026-12-10 10:00:00Z])
    assert_receive {:delivery_attempt, first}
    assert_receive {:delivery_attempt, second}
    assert [first, second] == [:firebase, :panchat]
  end

  test "slow Firebase can finish in the background after Panchat has sent" do
    member = user!("browser_a")
    assert {:ok, _} = BrowserPush.subscribe(member.id, @registration)
    stub_firebase!()
    stub_panchat!()
    test_pid = self()

    Req.Test.stub(Firebase, fn
      %{request_path: "/token"} = conn ->
        Req.Test.json(conn, %{"access_token" => "temporary-test-access-token"})

      conn ->
        send(test_pid, {:fcm_waiting, self()})

        receive do
          :release_fcm -> Req.Test.json(conn, %{"name" => "test-message"})
        after
          5_000 ->
            send(test_pid, :fcm_timed_out)
            conn |> put_status(400) |> Req.Test.json(%{"error" => "test timeout"})
        end
    end)

    assert {:ok, :sent} = BalanceReport.run_tick(~U[2026-12-10 10:00:00Z])
    assert_receive {:fcm_waiting, sender}
    assert_receive {:delivery_attempt, :panchat}
    refute_received :fcm_timed_out
    ref = Process.monitor(sender)
    send(sender, :release_fcm)
    assert_receive {:DOWN, ^ref, :process, ^sender, :normal}, 1_000
  end

  test "only treats an explicit FCM UNREGISTERED response as an expired token" do
    put_env(:firebase_http_options, plug: {Req.Test, Firebase})

    Req.Test.expect(Firebase, fn conn ->
      conn
      |> put_status(404)
      |> Req.Test.json(%{"error" => %{"details" => [%{"errorCode" => "UNREGISTERED"}]}})
    end)

    Req.Test.expect(Firebase, fn conn ->
      conn |> put_status(404) |> Req.Test.json(%{"error" => %{"status" => "NOT_FOUND"}})
    end)

    config = %{project: @project}
    assert :unregistered = Firebase.send(config, "access-token", @registration, %{})
    assert {:error, 404} = Firebase.send(config, "access-token", @registration, %{})
  end

  defp stub_firebase!(send_status \\ 200) do
    key = JOSE.JWK.generate_key({:rsa, 2048})
    {_, pem} = JOSE.JWK.to_pem(key)

    put_env(
      :firebase_push,
      Jason.encode!(%{project_id: @project, client_email: @email, private_key: pem})
    )

    put_env(:firebase_http_options, plug: {Req.Test, Firebase})
    Req.Test.set_req_test_to_shared()
    test_pid = self()

    Req.Test.stub(Firebase, fn conn ->
      {:ok, body, conn} = read_body(conn)
      send(test_pid, {:firebase_request, conn.host, conn.request_path, conn.req_headers, body})

      case conn.request_path do
        "/token" ->
          Req.Test.json(conn, %{"access_token" => "temporary-test-access-token"})

        _ ->
          send(test_pid, {:delivery_attempt, :firebase})
          conn |> put_status(send_status) |> Req.Test.json(%{"name" => "test-message"})
      end
    end)

    key
  end

  defp stub_panchat!(status \\ 200) do
    test_pid = self()

    Req.Test.stub(FoodStreet.Panchat, fn conn ->
      send(test_pid, {:delivery_attempt, :panchat})
      conn |> put_status(status) |> Req.Test.json(%{"success" => status == 200})
    end)
  end

  defp stub_intent!(intent, items \\ []) do
    Req.Test.stub(FoodStreet.Gemini, fn conn ->
      text = Jason.encode!(%{intent: intent, items: items})
      Req.Test.json(conn, %{"candidates" => [%{"content" => %{"parts" => [%{"text" => text}]}}]})
    end)
  end

  defp seller_message(id, text) do
    %{
      "event_type" => "messaging",
      "page_id" => "p1",
      "data" => %{
        "conversation" => %{"id" => "conv1", "type" => "INBOX"},
        "message" => %{"id" => id, "message" => text, "from" => %{"id" => "seller1"}}
      }
    }
  end

  defp assert_push(token, title, destination) do
    assert_receive {:firebase_request, "fcm.googleapis.com", _, _, raw}, 2_000

    assert %{
             "message" => %{
               "token" => ^token,
               "data" => %{"title" => ^title, "destination" => ^destination} = data
             }
           } = Jason.decode!(raw)

    assert {:ok, _} = Ecto.UUID.cast(data["notification_id"])
    data
  end

  defp authenticated(user) do
    {:ok, token, _} = Guardian.encode_and_sign(user)
    put_req_header(build_conn(), "authorization", "Bearer " <> token)
  end

  defp user!(name, opts \\ []) do
    attrs = %{name: name, username: name, email: "#{name}@example.com", password: "password123"}
    {:ok, user} = Accounts.create_user(Map.merge(attrs, Map.new(opts)))
    user
  end

  defp put_env(key, value) do
    previous = Application.fetch_env(:food_street, key)
    Application.put_env(:food_street, key, value)

    on_exit(fn ->
      case previous do
        {:ok, old} -> Application.put_env(:food_street, key, old)
        :error -> Application.delete_env(:food_street, key)
      end
    end)
  end
end
