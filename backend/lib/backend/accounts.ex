defmodule Backend.Accounts do
  alias Backend.Repo
  alias Backend.Accounts.User

  def register_user(attrs) do
    password_hash = Bcrypt.hash_pwd_salt(attrs["password"])

    user_attrs =
      attrs
      |> Map.delete("password")
      |> Map.put("password_hash", password_hash)

    %User{}
    |> User.changeset(user_attrs)
    |> Repo.insert()
  end
end
