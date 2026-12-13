class PagesController < ApplicationController
  def imprint
  end

  def privacy
  end

  def street_game
    render layout: "game"
  end
end
