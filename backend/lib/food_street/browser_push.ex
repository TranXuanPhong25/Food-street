defmodule FoodStreet.BrowserPush do
  @moduledoc false
  import Ecto.Query
  require Logger

  alias FoodStreet.BrowserPush.{Event, Firebase, Subscription}
  alias FoodStreet.Ordering.GroupOrder
  alias FoodStreet.Repo

  @priority_wait_ms 1_500

  def enabled?, do: not is_nil(Application.get_env(:food_street, :firebase_push))

  def subscribe(user_id, token) do
    %Subscription{user_id: user_id}
    |> Subscription.changeset(token)
    |> Repo.insert(
      on_conflict: {:replace, [:user_id, :updated_at]},
      conflict_target: :fcm_token,
      log: false
    )
  end

  def unsubscribe(user_id, token) do
    Subscription
    |> where([s], s.user_id == ^user_id and s.fcm_token == ^token)
    |> Repo.delete_all(log: false)

    :ok
  end

  def order_created({:ok, %GroupOrder{status: "open", id: id}}), do: notify(:group_opened, id)

  def order_created(_), do: :ok

  def notify(event, subject \\ nil), do: dispatch(event, subject, [])

  # Claim each key once so a redelivered webhook or repeated job tick never sends
  # the same browser notification again.
  def notify_once([_ | _] = keys, event, subject \\ nil), do: dispatch(event, subject, keys)

  defp dispatch(event, subject, keys) do
    if credential = Application.get_env(:food_street, :firebase_push) do
      {audience, payload} = Event.build(event, subject)

      if audience != [] and claim_dispatch(keys) do
        task =
          Task.Supervisor.async_nolink(FoodStreet.TaskSupervisor, fn ->
            deliver(credential, audience, payload)
          end)

        # Wait briefly for FCM; a slow send finishes in the background.
        case Task.yield(task, @priority_wait_ms) || Task.ignore(task) do
          {:exit, _} -> Logger.warning("FCM dispatch task exited")
          _ -> :ok
        end
      end
    end

    :ok
  end

  defp claim_dispatch([]), do: true

  defp claim_dispatch(keys) do
    now = NaiveDateTime.utc_now(:second)
    rows = keys |> Enum.uniq() |> Enum.sort() |> Enum.map(&%{event_key: &1, inserted_at: now})

    {inserted, _} =
      Repo.insert_all("browser_push_dispatches", rows,
        on_conflict: :nothing,
        conflict_target: :event_key
      )

    inserted > 0
  end

  defp deliver(credential, audience, payload) do
    subs =
      from(s in Subscription,
        join: u in assoc(s, :user),
        where: u.active == true,
        select: {s.user_id, s.fcm_token}
      )
      |> for_audience(audience)
      |> Repo.all()

    if subs != [] do
      with {:ok, config} <- Firebase.load_config(credential),
           {:ok, access_token} <- Firebase.access_token(config) do
        subs
        |> Task.async_stream(
          fn {user, token} ->
            {user, token,
             Firebase.send(config, access_token, token, Map.put(payload, :recipient_id, user))}
          end,
          max_concurrency: 4,
          ordered: false,
          timeout: 10_000,
          on_timeout: :kill_task
        )
        |> Enum.each(fn
          {:ok, {user, token, :unregistered}} -> unsubscribe(user, token)
          {:ok, {_, _, :ok}} -> :ok
          {:ok, {_, _, {:error, reason}}} -> Logger.warning("FCM send failed: #{inspect(reason)}")
          {:exit, _} -> Logger.warning("FCM send task exited")
        end)
      else
        {:error, reason} ->
          Logger.warning("FCM authorization failed: #{inspect(reason)}")
      end
    end
  end

  defp for_audience(query, :all), do: query
  defp for_audience(query, :admins), do: where(query, [_s, u], u.role == "admin")
  defp for_audience(query, ids) when is_list(ids), do: where(query, [s], s.user_id in ^ids)
end
