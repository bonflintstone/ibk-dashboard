require "rails_helper"

RSpec.describe "Street game leaderboard" do
  it "records a result and returns the board with the player's rank" do
    StreetGameScore.record(game: "innsbruck", name: "Ben", score: 9)

    post street_game_scores_path, params: { game: "innsbruck", name: "Anna", score: 5 }

    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to eq(
      "top" => [ { "name" => "Ben", "score" => 9 }, { "name" => "Anna", "score" => 5 } ], "rank" => 2, "best" => 5
    )
  end

  it "never lowers a player's best" do
    StreetGameScore.record(game: "innsbruck", name: "Anna", score: 9)

    post street_game_scores_path, params: { game: "innsbruck", name: "Anna", score: 5 }

    expect(response.parsed_body).to include("rank" => 1, "best" => 9)
  end

  it "refuses nonsense" do
    post street_game_scores_path, params: { game: "nowhere", name: "Anna", score: 5 }

    expect(response).to have_http_status(:unprocessable_content)
    expect(StreetGameScore.count).to eq(0)
  end

  it "lists the best result of every game" do
    StreetGameScore.record(game: "innsbruck", name: "Anna", score: 5)
    StreetGameScore.record(game: "innsbruck", name: "Ben", score: 9)
    StreetGameScore.record(game: "viertel:Wilten", name: "Anna", score: 4)

    get street_game_scores_path

    expect(response.parsed_body).to eq("records" => { "innsbruck" => 9, "viertel:Wilten" => 4 })
  end

  it "lists the top ten of a game" do
    12.times { |i| StreetGameScore.record(game: "viertel:Wilten", name: "Player #{i}", score: i + 1) }
    StreetGameScore.record(game: "innsbruck", name: "Elsewhere", score: 99)

    get street_game_scores_path, params: { game: "viertel:Wilten" }

    top = response.parsed_body.fetch("top")
    expect(top.size).to eq(10)
    expect(top.first).to eq("name" => "Player 11", "score" => 12)
  end
end
