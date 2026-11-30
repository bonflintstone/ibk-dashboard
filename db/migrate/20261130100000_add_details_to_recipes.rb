class AddDetailsToRecipes < ActiveRecord::Migration[8.1]
  def change
    add_column :recipes, :url, :string
    add_column :recipes, :summary, :text
    add_column :recipes, :image_url, :string
    add_column :recipes, :details_fetched_at, :datetime
  end
end
