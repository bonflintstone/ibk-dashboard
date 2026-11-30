class AddExcludedToRecipes < ActiveRecord::Migration[8.1]
  def change
    add_column :recipes, :excluded, :boolean, null: false, default: false
  end
end
