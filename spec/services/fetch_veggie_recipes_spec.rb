require "rails_helper"

RSpec.describe FetchVeggieRecipes do
  def item(title:, link:, date: "Mon, 18 May 2026 07:00:00 GMT")
    "<item><title>#{title}</title><link>#{link}</link><pubDate>#{date}</pubDate></item>"
  end

  def stub_source(*items)
    body = %(<?xml version="1.0"?><rss version="2.0"><channel>#{items.join}</channel></rss>)
    allow(HTTParty).to receive(:get).and_return(double(body:, code: 200))
  end

  it "stores title, link and date, dropping the site suffix" do
    stub_source(item(title: "Vegan Migas Recipe - Serious Eats", link: "https://example.com/migas"))

    described_class.call

    recipe = Recipe.sole
    expect(recipe.title).to eq("Vegan Migas Recipe")
    expect(recipe.link).to eq("https://example.com/migas")
    expect(recipe.published_at).to eq(Time.utc(2026, 5, 18, 7))
  end

  it "keeps known recipes untouched on later runs" do
    stub_source(item(title: "Vegan Migas", link: "https://example.com/migas"))
    described_class.call

    stub_source(
      item(title: "Vegan Migas", link: "https://example.com/migas", date: "Tue, 19 May 2026 07:00:00 GMT"),
      item(title: "Vegan Ragù", link: "https://example.com/ragu")
    )
    described_class.call

    expect(Recipe.count).to eq(2)
    expect(HTTParty).to have_received(:get)
      .with(anything, query: hash_including(q: /intitle:vegetarian/)).at_least(:once)
    expect(Recipe.find_by!(link: "https://example.com/migas").published_at).to eq(Time.utc(2026, 5, 18, 7))
  end

  it "skips items without a usable date" do
    stub_source(item(title: "Vegan Migas", link: "https://example.com/migas", date: "soon"))

    described_class.call

    expect(Recipe.count).to eq(0)
  end

  it "raises when the source returns nothing" do
    stub_source

    expect { described_class.call }.to raise_error(FetchVeggieRecipes::EmptyFeed)
  end
end
