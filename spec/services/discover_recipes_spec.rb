require "rails_helper"

RSpec.describe DiscoverRecipes do
  let(:messages) { double("messages") }

  def result(title, link, date: "3 days ago", snippet: "A snippet.")
    { "title" => title, "link" => link, "snippet" => snippet, "date" => date }
  end

  def stub_searches(vegetarian: [], vegan: [])
    allow(SerperSearch).to receive(:call).with("search", hash_including(q: /vegetarian/))
      .and_return({ "organic" => vegetarian })
    allow(SerperSearch).to receive(:call).with("search", hash_including(q: /vegan/))
      .and_return({ "organic" => vegan })
  end

  def stub_screening(meat_ids)
    allow(messages).to receive(:create) do |params|
      dishes = JSON.parse(params[:messages].first[:content]).map do |entry|
        { id: entry["id"], contains_meat_or_fish: meat_ids.include?(entry["id"]) }
      end
      double(content: [ double(type: :text, text: { dishes: }.to_json) ], stop_reason: :end_turn)
    end
  end

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("SERPER_API_KEY").and_return("serper-test")
    allow(Anthropic::Client).to receive(:new).and_return(double("Anthropic::Client", messages:))
    described_class.instance_variable_set(:@anthropic, nil)
  end

  it "stores new recipes and excludes only those Claude says contain meat or fish" do
    stub_searches(
      vegetarian: [
        result("Creamy White Bean Stroganoff Recipe", "https://www.seriouseats.com/stroganoff"),
        result("Singapore Rice Noodles Recipe", "https://www.google.com/goto?url=abc", date: "Nov 20, 2026")
      ],
      vegan: [ result("Brown Butter Blondies Recipe", "https://www.google.com/goto?url=def") ]
    )
    stub_screening([ 1 ])

    described_class.call

    stroganoff = Recipe.find_by!(title: "Creamy White Bean Stroganoff Recipe")
    expect(stroganoff).to have_attributes(url: "https://www.seriouseats.com/stroganoff", summary: "A snippet.", excluded: false)
    expect(stroganoff.published_at).to be_within(1.minute).of(3.days.ago)

    noodles = Recipe.find_by!(title: "Singapore Rice Noodles Recipe")
    expect(noodles).to have_attributes(url: nil, excluded: true)
    expect(noodles.published_at.to_date).to eq(Date.new(2026, 11, 20))

    expect(Recipe.find_by!(title: "Brown Butter Blondies Recipe").excluded).to be(false)
  end

  it "searches the given period" do
    stub_searches
    described_class.call(period: "cdr:1,cd_min:10/1/2026,cd_max:10/31/2026")

    expect(SerperSearch).to have_received(:call)
      .with("search", hash_including(tbs: "cdr:1,cd_min:10/1/2026,cd_max:10/31/2026")).twice
  end

  it "skips recipes already known by address or by the start of their title, and asks Claude nothing" do
    Recipe.create!(title: "Vegetarian Shepherd's Pie With Lentils and Mushrooms Recipe",
                   link: "https://news.google.com/rss/articles/one", published_at: 1.day.ago)
    Recipe.create!(title: "Some headline", link: "https://news.google.com/rss/articles/two",
                   url: "https://www.seriouseats.com/known", published_at: 1.day.ago)
    stub_searches(
      vegetarian: [
        result("Vegetarian Shepherd’s Pie With Lentils and Mushrooms ...", "https://www.google.com/goto?url=abc"),
        result("Known Page", "https://www.seriouseats.com/known")
      ]
    )
    stub_screening([])

    described_class.call

    expect(Recipe.count).to eq(2)
    expect(messages).not_to have_received(:create)
  end

  it "stores a recipe found by both searches once" do
    stub_searches(
      vegetarian: [ result("Easy Lentil Soup", "https://www.google.com/goto?url=abc") ],
      vegan: [ result("Easy Lentil Soup", "https://www.google.com/goto?url=def") ]
    )
    stub_screening([])

    described_class.call

    expect(Recipe.count).to eq(1)
  end

  it "stores nothing when the screening fails, so the recipes are judged on a later run" do
    stub_searches(vegetarian: [ result("Easy Lentil Soup", "https://www.seriouseats.com/soup") ])
    allow(messages).to receive(:create).and_raise(StandardError, "overloaded")

    expect { described_class.call }.to raise_error(StandardError, "overloaded")
    expect(Recipe.count).to eq(0)
  end
end
