defmodule Backend.Repo.Migrations.AddMessagesConvoInsertedAtIndex do
  use Ecto.Migration

  def change do
    create(index(:messages, [:convo_id, :inserted_at]))
  end
end
