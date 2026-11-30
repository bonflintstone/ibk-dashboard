class Recipe < ApplicationRecord
  validates :title, :link, :published_at, presence: true

  # The private feed has no login; its URL carries this token instead. It is
  # derived from the secret key base, so it needs no configuration of its own.
  def self.feed_token
    Rails.application.key_generator.generate_key("vegan recipe feed", 16).unpack1("H*")
  end
end
