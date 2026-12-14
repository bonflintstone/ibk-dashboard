# Leaderboard of the street game (/street-game). One row per player name and
# game, holding that player's best result: the streets found in a game with
# three lives. Practising is not ranked. Scores are reported by the browser
# and taken on trust.
class StreetGameScore < ApplicationRecord
  COMBINED_GAMES = %w[alles innsbruck innsbruck-zentrum innsbruck-lang plaetze innsbruck-nord innsbruck-ost innsbruck-sued innsbruck-west umgebung].freeze
  DATA_FILE = Rails.public_path.join("data/street_game.json")
  TOP = 10

  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, presence: true, length: { maximum: 20 }
  validates :game, inclusion: { in: ->(_) { games } }
  validates :score, numericality: { only_integer: true, greater_than: 0, less_than: 100_000 }

  scope :board, ->(game) { where(game:).order(score: :desc, updated_at: :asc) }

  # The games the map data offers: the combined ones and one per quarter.
  def self.games
    @games ||= COMBINED_GAMES + JSON.parse(DATA_FILE.read).fetch("zones").map { |zone| "viertel:#{zone.fetch("name")}" }
  end

  # Records a result, keeping only the player's best. Returns the record,
  # which is invalid (and unsaved) if the submission makes no sense.
  def self.record(game:, name:, score:)
    entry = find_or_initialize_by(game:, name: name.to_s.squish)
    entry.score = [ entry.score.to_i, score.to_i ].max
    entry.save
    entry
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  def rank
    self.class.where(game:).where("score > ?", score).count + 1
  end
end
