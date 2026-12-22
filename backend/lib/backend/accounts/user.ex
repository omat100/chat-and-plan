defmodule Backend.Accounts.User do
  use Ecto.Schema

  @primary_key {:user_id, :binary_id, autogenerate: true}

  schema "users" do
    field(:username, :string)
    field(:email, :string)
    field(:password_hash, :string)

    timestamps()
  end
end
