# Adds the recipe's own address, a short abstract and a picture to recipes of
# the private feed. seriouseats.com refuses scripted clients, so the details
# come from Google's results through the Serper search API: a web search for
# the address and abstract, then an image search for a picture of that page.
# Only the search snippet and the address of the picture are kept, never the
# recipe itself.
#
# A recipe is looked up once, whether or not a match was found. Without
# SERPER_API_KEY, or once Serper declines a request, the run ends and the
# remaining recipes wait for the next day.
class FetchRecipeDetails
  ENDPOINT = "https://google.serper.dev".freeze
  SITE = "seriouseats.com".freeze
  BATCH_SIZE = 20
  QUERY_WORDS = 8
  IGNORED_WORDS = %w[with from that this your these have recipe].freeze

  class Declined < StandardError; end

  def self.call
    return if ENV["SERPER_API_KEY"].blank?

    Recipe.where(details_fetched_at: nil).order(published_at: :desc).limit(BATCH_SIZE).each do |recipe|
      # The whole headline is often too specific for the site search.
      query = "site:#{SITE} #{straighten(recipe.title).split.first(QUERY_WORDS).join(" ")}"
      page = matching_page(recipe, search("search", query).fetch("organic", []))
      picture = page && search("images", query).fetch("images", []).find { |image| image["link"] == page["link"] }

      recipe.update!(
        url: page&.dig("link"),
        summary: page&.dig("snippet").presence,
        image_url: picture&.dig("imageUrl"),
        details_fetched_at: Time.current
      )
    end
  rescue Declined => error
    Rails.logger.warn("FetchRecipeDetails: #{error.message}, stopping this run")
  end

  def self.search(kind, query)
    response = HTTParty.post(
      "#{ENDPOINT}/#{kind}",
      headers: { "X-API-KEY" => ENV["SERPER_API_KEY"], "Content-Type" => "application/json" },
      body: { q: query, num: 10 }.to_json
    )
    raise Declined, "Serper answered HTTP #{response.code}" unless response.code == 200

    response.parsed_response
  end

  # Results are ranked by relevance, so the first one may be another recipe.
  # The feed's headline and the page's own title often differ, so a result
  # also counts when most of its title's words appear in the headline.
  def self.matching_page(recipe, results)
    on_site = results.select { |result| result["link"].to_s.match?(%r{\Ahttps://(www\.)?#{Regexp.escape(SITE)}/}) }
    wanted = normalize(recipe.title)

    on_site.find { |result| same_title?(wanted, normalize(result["title"])) } ||
      on_site.find { |result| similar_title?(wanted, normalize(result["title"])) }
  end

  def self.same_title?(wanted, found)
    found.present? && (found.include?(wanted) || wanted.include?(found))
  end

  def self.similar_title?(wanted, found)
    found_words = significant_words(found)
    shared = found_words & significant_words(wanted)
    shared.size >= 3 && shared.size >= 0.6 * found_words.size
  end

  def self.significant_words(title)
    title.split.map { |word| word.delete_suffix("s") }.select { |word| word.length > 3 }.uniq - IGNORED_WORDS
  end

  def self.normalize(title)
    straighten(title).downcase.delete_suffix(" ...").delete_suffix(" - serious eats").delete_suffix(" recipe")
      .gsub(/[^a-z0-9]+/, " ").strip
  end

  def self.straighten(text)
    text.to_s.tr("’‘“”", %q(''""))
  end

  private_class_method :search, :matching_page, :same_title?, :similar_title?, :significant_words,
                       :normalize, :straighten
end
