defmodule Backend.Accounts.User do
  use Ecto.Schema

  @primary_key {:user_id, :binary_id, autogenerate: true}

  schema "users" do
    field(:username, :string)
    field(:email, :string)
    field(:password_hash, :string)

    timestamps()
  end

  def changeset(user, attrs) do
    user
    |> Ecto.Changeset.cast(attrs, [:username, :email, :password_hash])
    |> Ecto.Changeset.validate_required([:username, :email, :password_hash])
    |> Ecto.Changeset.unique_constraint(:username)
    |> Ecto.Changeset.unique_constraint(:email)
  end
end
