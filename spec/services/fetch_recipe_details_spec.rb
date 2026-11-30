require "rails_helper"

RSpec.describe FetchRecipeDetails do
  let(:page) do
    {
      "title" => "Vegan Migas (Mexican-Style Fried Tortillas With Tofu) Recipe - Serious Eats",
      "link" => "https://www.seriouseats.com/vegan-migas",
      "snippet" => "Crisp tortillas with tofu."
    }
  end
  let(:picture) { { "link" => page["link"], "imageUrl" => "https://www.seriouseats.com/thmb/migas.jpg" } }

  def create_recipe(**attributes)
    Recipe.create!(title: "Vegan Migas (Mexican-Style Fried Tortillas With Tofu) Recipe",
                   link: "https://news.google.com/rss/articles/CBMiABC?oc=5", published_at: 1.day.ago, **attributes)
  end

  def stub_search(pages: [], pictures: [], code: 200)
    allow(HTTParty).to receive(:post).with("https://google.serper.dev/search", anything)
      .and_return(double(code:, parsed_response: { "organic" => pages }))
    allow(HTTParty).to receive(:post).with("https://google.serper.dev/images", anything)
      .and_return(double(code:, parsed_response: { "images" => pictures }))
  end

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("SERPER_API_KEY").and_return("serper-test")
  end

  it "stores address, abstract and the picture belonging to the matching page" do
    recipe = create_recipe
    other_page = page.merge("title" => "Chilaquiles Recipe", "link" => "https://www.seriouseats.com/chilaquiles")
    other_picture = { "link" => other_page["link"], "imageUrl" => "https://www.seriouseats.com/thmb/other.jpg" }
    stub_search(pages: [ other_page, page ], pictures: [ other_picture, picture ])

    described_class.call

    expect(recipe.reload).to have_attributes(
      url: "https://www.seriouseats.com/vegan-migas",
      summary: "Crisp tortillas with tofu.",
      image_url: "https://www.seriouseats.com/thmb/migas.jpg"
    )
    expect(recipe.details_fetched_at).to be_present
  end

  it "searches the recipe site for the start of the title with the API key" do
    create_recipe(title: "This Lentil and Mushroom Shepherd’s Pie Has a Golden Mashed Potato Topping")
    stub_search

    described_class.call

    expect(HTTParty).to have_received(:post).with("https://google.serper.dev/search", anything) do |_url, options|
      expect(options[:headers]["X-API-KEY"]).to eq("serper-test")
      expect(JSON.parse(options[:body])["q"]).to eq("site:seriouseats.com This Lentil and Mushroom Shepherd's Pie Has a")
    end
  end

  it "accepts a page whose own title shares most words with the headline" do
    recipe = create_recipe(title: "This Lentil and Mushroom Shepherd’s Pie Has a Golden Mashed Potato Topping")
    stub_search(pages: [
      page.merge("title" => "9 Easy Summer Pasta Recipes Packed With Peak-Season ...", "link" => "https://www.seriouseats.com/pasta"),
      page.merge("title" => "Vegetarian Shepherd's Pie With Lentils and Mushrooms", "link" => "https://www.seriouseats.com/pie")
    ])

    described_class.call

    expect(recipe.reload.url).to eq("https://www.seriouseats.com/pie")
  end

  it "takes no details from another recipe or another site, and does not look again" do
    recipe = create_recipe
    stub_search(pages: [
      page.merge("title" => "Chilaquiles Recipe"),
      page.merge("link" => "https://example.com/vegan-migas")
    ], pictures: [ picture ])

    described_class.call
    described_class.call

    expect(recipe.reload).to have_attributes(url: nil, summary: nil, image_url: nil)
    expect(recipe.details_fetched_at).to be_present
    expect(HTTParty).to have_received(:post).once
  end

  it "only looks for the picture when the address is already known" do
    recipe = create_recipe(url: page["link"], summary: "Known snippet.")
    stub_search(pictures: [ picture ])

    described_class.call

    expect(HTTParty).not_to have_received(:post).with("https://google.serper.dev/search", anything)
    expect(recipe.reload).to have_attributes(
      summary: "Known snippet.", image_url: "https://www.seriouseats.com/thmb/migas.jpg"
    )
  end

  it "excludes a recipe whose page another recipe already has" do
    create_recipe(link: "https://news.google.com/rss/articles/first", url: page["link"], details_fetched_at: 1.day.ago)
    duplicate = create_recipe
    stub_search(pages: [ page ], pictures: [ picture ])

    described_class.call

    expect(duplicate.reload).to have_attributes(excluded: true, url: nil)
    expect(HTTParty).not_to have_received(:post).with("https://google.serper.dev/images", anything)
  end

  it "leaves excluded recipes alone" do
    create_recipe(excluded: true)
    stub_search(pages: [ page ])

    described_class.call

    expect(HTTParty).not_to have_received(:post)
  end

  it "stops the run when Serper declines and retries those recipes later" do
    first = create_recipe
    second = create_recipe(link: "https://news.google.com/rss/articles/other", published_at: 2.days.ago)
    stub_search(code: 429)

    described_class.call

    expect(HTTParty).to have_received(:post).once
    expect([ first.reload.details_fetched_at, second.reload.details_fetched_at ]).to eq([ nil, nil ])
  end

  it "does nothing without an API key" do
    create_recipe
    allow(ENV).to receive(:[]).with("SERPER_API_KEY").and_return(nil)
    stub_search(pages: [ page ])

    described_class.call

    expect(HTTParty).not_to have_received(:post)
  end
end
