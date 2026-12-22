defmodule BackendWeb.AuthController do
  use BackendWeb, :controller

  alias Backend.Accounts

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
end
