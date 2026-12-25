defmodule FoodStreet.Repo.Migrations.DropPanchatData do
  use Ecto.Migration

  # Bảng settings chỉ chứa Panchat token. Rollback dựng lại cấu trúc, không khôi phục dữ liệu.
  def up do
    drop table(:settings)

    alter table(:users) do
      remove :panchat_user_id
    end
  end

  def down do
    alter table(:users) do
      add :panchat_user_id, :string
    end

    create table(:settings, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :key, :string, null: false
      add :value, :text
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:settings, [:user_id, :key])
  end
end
