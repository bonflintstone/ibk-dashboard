# Collects Serious Eats recipes with "vegan" or "vegetarian" in the title for
# the private recipe feed. seriouseats.com turns away scripted clients, so the
# list comes from Google News' search feed rather than from the site itself.
# Only title, link and date are kept. Recipes already known are left
# untouched, so a run that finds nothing new changes nothing.
class FetchVeggieRecipes
  SOURCE_URL = "https://news.google.com/rss/search".freeze
  # One search per term: a combined OR search is cut off at 100 results and
  # drops most of the vegetarian ones.
  SEARCHES = [ "site:seriouseats.com intitle:vegan", "site:seriouseats.com intitle:vegetarian" ].freeze

  class EmptyFeed < StandardError; end

  def self.call
    SEARCHES.each { |search| fetch(search) }
  end

  def self.fetch(search)
    response = HTTParty.get(SOURCE_URL, query: { q: search, hl: "en-US", gl: "US", ceid: "US:en" })
    items = Nokogiri::XML(response.body).xpath("/rss/channel/item")
    raise EmptyFeed, "no items for #{search.inspect} (HTTP #{response.code})" if items.empty?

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

  private_class_method :fetch, :parse_date
end
