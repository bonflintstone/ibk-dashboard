class CreateRecipes < ActiveRecord::Migration[8.1]
  def change
    create_table :recipes do |t|
      t.string :title, null: false
      t.string :link, null: false, index: { unique: true }
      t.datetime :published_at, null: false, index: true

      t.timestamps
    end
  end
end
