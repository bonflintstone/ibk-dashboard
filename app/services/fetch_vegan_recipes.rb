# Collects Serious Eats recipes with "vegan" in the title for the private
# recipe feed. seriouseats.com turns away scripted clients, so the list comes
# from Google News' search feed rather than from the site itself. Only title,
# link and date are kept. Recipes already known are left untouched, so a run
# that finds nothing new changes nothing.
class FetchVeganRecipes
  SOURCE_URL = "https://news.google.com/rss/search".freeze
  QUERY = { q: "site:seriouseats.com intitle:vegan", hl: "en-US", gl: "US", ceid: "US:en" }.freeze

  class EmptyFeed < StandardError; end

  def self.call
    response = HTTParty.get(SOURCE_URL, query: QUERY)
    items = Nokogiri::XML(response.body).xpath("/rss/channel/item")
    raise EmptyFeed, "recipe source returned no items (HTTP #{response.code})" if items.empty?

    items.each do |item|
      link = item.at_xpath("link")&.text.presence
      title = item.at_xpath("title")&.text.to_s.delete_suffix(" - Serious Eats").strip
      published_at = parse_date(item.at_xpath("pubDate")&.text)
      next if link.nil? || title.blank? || published_at.nil?

      Recipe.create_with(title:, published_at:).find_or_create_by!(link:)
    end
  end

  def self.parse_date(text)
    Time.rfc2822(text.to_s).in_time_zone
  rescue ArgumentError
    nil
  end

  private_class_method :parse_date
end
