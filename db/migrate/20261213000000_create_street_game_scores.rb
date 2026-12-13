class CreateStreetGameScores < ActiveRecord::Migration[8.1]
  def change
    create_table :street_game_scores do |t|
      t.string :game, null: false
      t.string :name, null: false
      t.integer :score, null: false
      t.timestamps

      t.index %i[game name], unique: true
      t.index %i[game score]
    end
  end
end
