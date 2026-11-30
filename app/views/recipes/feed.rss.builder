xml.instruct! :xml, version: "1.0"
xml.rss version: "2.0" do
  xml.channel do
    xml.title "Serious Eats – Vegan & Vegetarian"
    xml.description "Vegan and vegetarian recipes from Serious Eats"
    xml.link "https://www.seriouseats.com/"
    xml.language "en"
    xml.lastBuildDate (@recipes.first&.published_at || Time.current).rfc2822

    @recipes.each do |recipe|
      xml.item do
        xml.title recipe.title
        xml.link recipe.link
        xml.guid recipe.link, isPermaLink: "true"
        xml.pubDate recipe.published_at.rfc2822
      end
    end
  end
end
