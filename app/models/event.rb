class Event < ApplicationRecord
  # Every event is assigned one of these by the Claude API (CategorizeEvents,
  # or FetchInstagram during extraction). nil means "not categorized yet" and
  # is displayed as "Andere" until the next categorization run.
  CATEGORIES = [ "Theater", "Konzerte", "Party", "Kultur", "Workshop", "Politik", "Kinder", "Andere" ].freeze

  ORGANIZATIONS = [
    "Theater Praesent", "Brux", "Tiroler Landestheater", "Kellertheater",
    "Treibhaus", "Die Bäckerei", "Innsbruck Music Hall", "Haus der Musik",
    "SNKTBRTLM", "Gans Anders", "Montagu", "Theater unter Sternen", "PMK",
    "Leokino Open Air", "Andere"
  ].freeze

  # ORGANIZATIONS plus the organizations scraped via InstagramProfile.
  def self.organizations = ORGANIZATIONS + InstagramProfile.order(:organization).pluck(:organization)

  enum :source, { scraper: 0, webform: 1 }

  validates :name, :location, :datetime, :link, presence: true
  validates :name, uniqueness: { scope: [ :datetime, :organization ] }
  validates :organization, inclusion: { in: ->(_event) { Event.organizations } }
  validates :category, inclusion: { in: CATEGORIES }, allow_nil: true
  # The link is rendered as an href, so a visitor must not be able to submit
  # a javascript: (or other non-web) URL.
  validates :link, format: { with: %r{\Ahttps?://\S+\z}i, message: "muss mit http:// oder https:// beginnen" },
                   allow_blank: true, if: :webform?
  # Webform submissions in the past would be saved but never shown (the
  # dashboard only lists today onward), so reject them at the source. Scrapers
  # are exempt — they legitimately re-import events on their start day.
  validate :datetime_not_in_past, on: :create, if: :webform?

  scope :published, -> { where.not(approved_at: nil).or(where(source: :scraper)) }
  scope :to_approve, -> { where(approved_at: nil).where(source: :webform) }
  scope :approved, -> { where.not(approved_at: nil) }

  def date = datetime.to_date

  # The link for use in an href or feed: nil unless it is a web URL, whatever
  # is stored.
  def web_link = link.to_s.match?(%r{\Ahttps?://}i) ? link : nil

  # The identifier bookmarks are stored under (see Bookmark). Must match the
  # key the events list renders into data-bookmark-key.
  def bookmark_key = "#{name}|#{datetime.iso8601}|#{organization}"

  def display_category = category || "Andere"

  def source_enum = [ :scraper, :webform ] # for rails_admin
  def category_enum = CATEGORIES # for rails_admin

  private

  def datetime_not_in_past
    return if datetime.blank? || datetime >= Date.current.beginning_of_day

    errors.add(:datetime, "darf nicht in der Vergangenheit liegen")
  end
end
