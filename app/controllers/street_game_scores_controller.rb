# Leaderboard behind the street game, as JSON: the top results of one game,
# or without a game the best result of every game.
class StreetGameScoresController < ApplicationController
  rate_limit to: 30, within: 1.minute, only: :create

  def index
    if params[:game].present?
      render json: { top: top }
    else
      render json: { records: StreetGameScore.group(:game).maximum(:score) }
    end
  end

  def create
    entry = StreetGameScore.record(game: params[:game].to_s, name: params[:name].to_s, score: params[:score].to_i)
    if entry.persisted? && entry.errors.empty?
      render json: { top: top, rank: entry.rank, best: entry.score }
    else
      render json: { errors: entry.errors.full_messages }, status: :unprocessable_content
    end
  end

  private

  def top
    StreetGameScore.board(params[:game].to_s).limit(StreetGameScore::TOP).map do |entry|
      { name: entry.name, score: entry.score }
    end
  end
end
