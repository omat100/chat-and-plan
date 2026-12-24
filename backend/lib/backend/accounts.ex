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

  def generate_token(user) do
    claims = %{
      "sub" => user.user_id,
      "username" => user.username
    }

    signer = Joken.Signer.create("HS256", System.fetch_env!("JWT_SECRET"))
    Joken.encode_and_sign(claims, signer)
  end

  def check_user(attrs) do
    # password_hash = Bcrypt.hash_pwd_salt(attrs["password"])
    user = Repo.get_by(User, email: attrs["email"])

    case user do
      # hash_in_db = user.password
      nil ->
        {:error, "User not found"}

      user ->
        if Bcrypt.verify_pass(attrs["password"], user.password_hash) do
          generate_token(user)
        else
          {:error, "Invalid password"}
        end
    end
  end

  def get_jwt_identity(token) do
    signer = Joken.Signer.create("HS256", System.fetch_env!("JWT_SECRET"))

    case Joken.verify(token, signer) do
      {:ok, claims} ->
        {:ok, claims["sub"]}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def get_user(user_id) do
    case Repo.get(Backend.Accounts.User, user_id) do
      nil -> {:error, "User not found"}
      user -> {:ok, user.username}
    end
  end
end
