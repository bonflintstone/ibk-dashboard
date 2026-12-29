require "rails_helper"

RSpec.describe "Recipe feed" do
  before do
    Recipe.create!(title: "Older", link: "https://example.com/older", published_at: 2.days.ago)
    Recipe.create!(title: "Newer", link: "https://example.com/newer", published_at: 1.day.ago)
  end

  it "renders the recipes newest first behind the token" do
    get recipe_feed_path(Recipe.feed_token)

    expect(response).to have_http_status(:success)
    expect(response.media_type).to eq("application/rss+xml")
    expect(response.headers["X-Robots-Tag"]).to include("noindex")

    rss = Nokogiri::XML(response.body)
    expect(rss.errors).to be_empty
    expect(rss.xpath("/rss/channel/item/title").map(&:text)).to eq(%w[Newer Older])
    expect(rss.at_xpath("/rss/channel/item/link").text).to eq("https://example.com/newer")
  end

  it "also takes the token as a query parameter" do
    get recipes_path(token: Recipe.feed_token)

    expect(response).to have_http_status(:success)
    expect(response.media_type).to eq("application/rss+xml")
  end

  it "shows the recipe's own address, abstract and picture once known" do
    Recipe.create!(title: "Detailed", link: "https://example.com/redirect", published_at: 1.hour.ago,
                   url: "https://example.com/recipe", summary: "Tofu & more",
                   image_url: "https://example.com/picture.jpg")

    get recipe_feed_path(Recipe.feed_token)

    item = Nokogiri::XML(response.body).at_xpath("/rss/channel/item")
    expect(item.at_xpath("link").text).to eq("https://example.com/recipe")
    expect(item.at_xpath("guid").text).to eq("https://example.com/redirect")
    description = Nokogiri::HTML.fragment(item.at_xpath("description").text)
    expect(description.at_css("img")["src"]).to eq("https://example.com/picture.jpg")
    expect(description.at_css("p").text).to eq("Tofu & more")
  end

  it "leaves out excluded recipes" do
    Recipe.create!(title: "With meat", link: "https://example.com/meat", published_at: 1.hour.ago, excluded: true)

    get recipe_feed_path(Recipe.feed_token)

    expect(Nokogiri::XML(response.body).xpath("/rss/channel/item/title").map(&:text)).to eq(%w[Newer Older])
  end

  it "answers 404 for a wrong token" do
    get recipe_feed_path("nope")

    expect(response).to have_http_status(:not_found)
  end
end
