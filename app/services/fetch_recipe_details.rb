# Adds the recipe's own address, a short abstract and a picture to recipes of
# the private feed. seriouseats.com refuses scripted clients, so the details
# come from Google's results through the Serper search API: a web search for
# the address and abstract, then an image search for a picture of that page.
# Only the search snippet and the address of the picture are kept, never the
# recipe itself.
#
# A recipe is looked up once, whether or not a match was found. Recipes that
# DiscoverRecipes stored with their address only need the picture. A recipe
# whose address another one already has is the same page under a second
# headline and gets excluded from the feed. Without SERPER_API_KEY, or once
# Serper declines a request, the run ends and the remaining recipes wait for
# the next day.
class FetchRecipeDetails
  SITE = "seriouseats.com".freeze
  BATCH_SIZE = 20
  QUERY_WORDS = 8
  IGNORED_WORDS = %w[with from that this your these have recipe].freeze

  def self.call
    return if ENV["SERPER_API_KEY"].blank?

    pending = Recipe.where(excluded: false, details_fetched_at: nil).order(published_at: :desc).limit(BATCH_SIZE)
    pending.each do |recipe|
      # The whole headline is often too specific for the site search.
      query = "site:#{SITE} #{straighten(recipe.title).delete_suffix(" ...").split.first(QUERY_WORDS).join(" ")}"
      page = known_page(recipe) || matching_page(recipe, SerperSearch.call("search", q: query).fetch("organic", []))

      if page && Recipe.where(url: page["link"]).where.not(id: recipe.id).exists?
        recipe.update!(excluded: true, details_fetched_at: Time.current)
        next
      end

      pictures = page ? SerperSearch.call("images", q: query).fetch("images", []) : []
      recipe.update!(
        url: page&.dig("link"),
        summary: page&.dig("snippet").presence,
        image_url: pictures.find { |image| image["link"] == page["link"] }&.dig("imageUrl"),
        details_fetched_at: Time.current
      )
    end
  rescue SerperSearch::Declined => error
    Rails.logger.warn("FetchRecipeDetails: #{error.message}, stopping this run")
  end

  def self.known_page(recipe)
    { "link" => recipe.url, "snippet" => recipe.summary } if recipe.url.present?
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

  private_class_method :known_page, :matching_page, :same_title?, :similar_title?, :significant_words,
                       :normalize, :straighten
end
