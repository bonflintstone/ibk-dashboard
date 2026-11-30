class RecipesController < ApplicationController
  def feed
    unless ActiveSupport::SecurityUtils.secure_compare(params[:token].to_s, Recipe.feed_token)
      head :not_found
      return
    end

    response.headers["X-Robots-Tag"] = "noindex, nofollow"
    @recipes = Recipe.where(excluded: false).order(published_at: :desc).limit(1000)
  end
end
