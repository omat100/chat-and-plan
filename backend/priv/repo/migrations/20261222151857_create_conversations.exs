defmodule Backend.Repo.Migrations.CreateConversations do
  use Ecto.Migration

  def change do
    create table(:conversations, primary_key: false) do
      add(:conversation_id, :binary_id, primary_key: true)
      add(:group_name, :string)

      add(
        :member_id,
        references(:users, column: :user_id, type: :binary_id)
      )

      timestamps()
    end
  end
end
