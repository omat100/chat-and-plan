defmodule BackendWeb.AuthController do
  use BackendWeb, :controller

  alias Backend.Accounts

  def me(conn, _params) do
    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case Accounts.get_jwt_identity(token) do
      {:ok, user_id} ->
        json(conn, %{user_id: user_id})

      {:error, _reason} ->
        conn
        |> put_status(:unauthorized)
        |> json(%{error: "Invalid token"})
    end
  end

  def register(conn, params) do
    case Accounts.register_user(params) do
      {:ok, user} ->
        json(conn, %{
          message: "User registered",
          user: %{
            user_id: user.user_id,
            username: user.username,
            email: user.email
          }
        })

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{errors: inspect(changeset.errors)})
    end
  end

  def login(conn, params) do
    case Accounts.check_user(params) do
      {:error, reason} ->
        conn
        |> put_status(:unauthorized)
        |> json(%{error: reason})

      {:ok, token, _claims} ->
        json(conn, %{token: token})
    end
  end
end
