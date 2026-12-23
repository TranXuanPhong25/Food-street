defmodule FoodStreet.BrowserPush.Firebase do
  @moduledoc false
  @token_url "https://oauth2.googleapis.com/token"
  @scope "https://www.googleapis.com/auth/firebase.messaging"

  def load_config(value) do
    with {:ok, %{"project_id" => project, "client_email" => email, "private_key" => pem}} <-
           Jason.decode(value),
         true <- is_binary(project) and Regex.match?(~r/\A[a-z][a-z0-9-]{4,29}\z/, project),
         true <- is_binary(email) and email != "",
         true <- is_binary(pem),
         %JOSE.JWK{} = key <- JOSE.JWK.from_pem(pem) do
      {:ok, %{project: project, email: email, key: key}}
    else
      _ -> {:error, :invalid_firebase_credential}
    end
  rescue
    _ -> {:error, :invalid_firebase_credential}
  end

  def access_token(%{email: email, key: key}) do
    now = System.system_time(:second)

    claims = %{
      "iss" => email,
      "scope" => @scope,
      "aud" => @token_url,
      "iat" => now,
      "exp" => now + 3600
    }

    {_, assertion} =
      key
      |> JOSE.JWT.sign(%{"alg" => "RS256"}, claims)
      |> JOSE.JWS.compact()

    case post(@token_url,
           form: [
             grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
             assertion: assertion
           ]
         ) do
      {:ok, %{status: 200, body: %{"access_token" => token}}} when is_binary(token) ->
        {:ok, token}

      {:ok, %{status: status}} ->
        {:error, {:oauth_http, status}}

      {:error, _} ->
        {:error, :oauth_unavailable}
    end
  rescue
    _ -> {:error, :oauth_request_failed}
  end

  def send(%{project: project}, access_token, registration_token, payload) do
    message = %{
      token: registration_token,
      # Data-only so the service worker handles the notification click consistently.
      data: payload,
      # Máy đang ngủ hoặc Chrome đang tắt vẫn nhận được khi quay lại trong 1 giờ.
      webpush: %{headers: %{"TTL" => "3600", "Urgency" => "high"}}
    }

    case post("https://fcm.googleapis.com/v1/projects/#{project}/messages:send",
           auth: {:bearer, access_token},
           json: %{message: message}
         ) do
      {:ok, %{status: 200}} ->
        :ok

      {:ok, %{status: 404, body: body}} ->
        if unregistered?(body), do: :unregistered, else: {:error, 404}

      {:ok, %{status: status}} ->
        {:error, status}

      {:error, _} ->
        {:error, :fcm_unavailable}
    end
  rescue
    _ -> {:error, :fcm_request_failed}
  end

  defp unregistered?(%{"error" => %{"details" => details}}) when is_list(details),
    do: Enum.any?(details, &match?(%{"errorCode" => "UNREGISTERED"}, &1))

  defp unregistered?(_), do: false

  defp post(url, options) do
    request_options = Application.get_env(:food_street, :firebase_http_options, [])

    Req.post(
      url,
      [receive_timeout: 8_000, retry: false, redirect: false] ++ options ++ request_options
    )
  end
end
