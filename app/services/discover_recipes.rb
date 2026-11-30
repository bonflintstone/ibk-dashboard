# Finds recently published Serious Eats recipes for the private feed that
# FetchVeggieRecipes misses because their title says neither "vegan" nor
# "vegetarian". Google's results for those words are loose, so Claude screens
# the new ones: a recipe is kept unless it clearly contains meat or fish.
# Screened-out recipes are stored as excluded, so they are judged only once.
#
# `period` is Google's date filter: "qdr:w" for the past week, or a range such
# as "cdr:1,cd_min:10/1/2026,cd_max:10/31/2026" to fill in an earlier month.
# Recipes already known, by address or title, are skipped.
class DiscoverRecipes
  SEARCHES = [ "site:seriouseats.com vegetarian recipe", "site:seriouseats.com vegan recipe" ].freeze
  SITE_URL = %r{\Ahttps://(www\.)?seriouseats\.com/}
  # Picking out meat and fish dishes is simple classification, so this runs
  # on the cheap Haiku model at low effort.
  MODEL = :"claude-haiku-5-5"

  SCREENING_SCHEMA = {
    type: "object",
    properties: {
      dishes: {
        type: "array",
        items: {
          type: "object",
          properties: {
            id: { type: "integer", description: "The entry's id, exactly as given" },
            contains_meat_or_fish: { type: "boolean" }
          },
          required: %w[id contains_meat_or_fish],
          additionalProperties: false
        }
      }
    },
    required: %w[dishes],
    additionalProperties: false
  }.freeze

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You screen entries for a vegetarian recipe feed. You receive a JSON list of pages from
    a cooking website (id, title, snippet) and decide for each one whether it clearly
    contains meat, poultry, fish or seafood.

    Answer true only when the title or snippet makes that clear: it names such an
    ingredient, the dish contains one by definition, or it is a collection built around
    meat or fish dishes. Dairy, eggs and honey are fine. Answer false for everything else,
    including desserts, drinks, mixed collections and anything you cannot tell: a
    wrongly kept recipe is a small problem, a wrongly removed one is not.
  PROMPT

  def self.call(period: "qdr:w")
    return if ENV["SERPER_API_KEY"].blank?

    candidates = new_candidates(period)
    return if candidates.empty?

    with_meat_or_fish = screen(candidates)
    candidates.each_with_index do |candidate, index|
      link = candidate["link"]
      Recipe.create!(
        title: candidate["title"], link:, url: (link if link.match?(SITE_URL)),
        summary: candidate["snippet"].presence, published_at: published_at(candidate["date"]),
        excluded: with_meat_or_fish.include?(index)
      )
    end
  end

  def self.new_candidates(period)
    known_titles = Recipe.pluck(:title).map { |title| normalize(title) }
    known_addresses = Recipe.pluck(:link, :url).flatten.compact.to_set
    candidates = []

    SEARCHES.each do |search|
      SerperSearch.call("search", q: search, tbs: period).fetch("organic", []).each do |result|
        title = normalize(result["title"])
        next if title.blank? || result["link"].blank? || known_addresses.include?(result["link"])
        next if known_titles.any? { |known| known.start_with?(title) }

        known_titles << title
        known_addresses << result["link"]
        candidates << result
      end
    end

    candidates
  end

  # Indexes of the candidates that clearly contain meat or fish.
  def self.screen(candidates)
    entries = candidates.each_with_index.map do |candidate, index|
      { id: index, title: candidate["title"], snippet: candidate["snippet"] }
    end
    message = anthropic.messages.create(
      model: MODEL,
      max_tokens: 16000,
      thinking: { type: "adaptive" },
      system_: SYSTEM_PROMPT,
      messages: [ { role: "user", content: entries.to_json } ],
      output_config: { effort: "low", format: { type: "json_schema", schema: SCREENING_SCHEMA } }
    )

    json = message.content.find { |block| block.type == :text }&.text
    raise "Claude returned no text content (stop_reason: #{message.stop_reason})" if json.nil?

    JSON.parse(json).fetch("dishes").select { |dish| dish["contains_meat_or_fish"] }.to_set { |dish| dish["id"] }
  end

  # Google gives recent dates as "3 days ago" and older ones as "Nov 4, 2026".
  def self.published_at(text)
    if (match = text.to_s.match(/(\d+) (minute|hour|day|week|month)s? ago/))
      match[1].to_i.public_send(match[2]).ago
    else
      Time.zone.parse(text.to_s) || Time.current
    end
  rescue ArgumentError
    Time.current
  end

  # Google cuts long titles off with " ...", so a known title may only start
  # with what a result shows.
  def self.normalize(title)
    title.to_s.tr("’‘", "''").downcase.delete_suffix(" ...").delete_suffix(" - serious eats")
      .gsub(/[^a-z0-9]+/, " ").strip
  end

  def self.anthropic
    @anthropic ||= Anthropic::Client.new
  end

  private_class_method :new_candidates, :screen, :published_at, :normalize, :anthropic
end
