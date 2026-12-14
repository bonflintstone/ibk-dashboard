require "rails_helper"

RSpec.describe StreetGameScore do
  def record(**attributes)
    described_class.record(game: "innsbruck", name: "Anna", score: 5, **attributes)
  end

  it "keeps only a player's best result per game" do
    record(score: 5)
    record(score: 12)
    record(score: 7)
    record(game: "viertel:Wilten", score: 3)

    expect(described_class.board("innsbruck").pluck(:name, :score)).to eq([ [ "Anna", 12 ] ])
    expect(described_class.board("viertel:Wilten").pluck(:score)).to eq([ 3 ])
  end

  it "ranks players by score" do
    record(name: "Anna", score: 5)
    record(name: "Ben", score: 9)
    third = record(name: " Cem  ", score: 2)

    expect(described_class.board("innsbruck").pluck(:name)).to eq(%w[Ben Anna Cem])
    expect(third.rank).to eq(3)
  end

  it "accepts the quarters of the map as games" do
    expect(record(game: "viertel:Wilten")).to be_persisted
  end

  it "accepts the centre, the long streets, the squares and the four parts of the city as games" do
    %w[innsbruck-zentrum innsbruck-lang plaetze innsbruck-nord innsbruck-ost innsbruck-sued innsbruck-west].each do |game|
      expect(record(game:)).to be_persisted
    end
  end

  it "rejects unknown games, empty names and impossible scores" do
    expect(record(game: "viertel:Atlantis")).not_to be_persisted
    expect(record(name: "  ")).not_to be_persisted
    expect(record(name: "x" * 21)).not_to be_persisted
    expect(record(score: 0)).not_to be_persisted
    expect(record(score: 1_000_000)).not_to be_persisted
  end
end
