defmodule Backend.Repo.Migrations.CreateConversationMembers do
  use Ecto.Migration

  def change do
    create table(:conversation_members, primary_key: false) do
      add(
        :conversation_id,
        references(:conversations,
          column: :conversation_id,
          type: :binary_id,
          on_delete: :delete_all
        ),
        primary_key: true
      )

      add(
        :user_id,
        references(:users,
          column: :user_id,
          type: :binary_id,
          on_delete: :delete_all
        ),
        primary_key: true
      )
    end

    create(index(:conversation_members, [:user_id]))

    alter table(:conversations) do
      remove(:member_id, :binary_id)
    end
  end
end
