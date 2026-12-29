# JSON API behind the browser-side bookmark store. There are no accounts:
# a BookmarkList's token is the only credential (see BookmarkList).
class BookmarksController < ApplicationController
  # Anyone can write here without a token, so writes are limited per IP and
  # each request is capped in how many keys, and how long a key, it may add.
  MAX_KEYS_PER_REQUEST = 200
  MAX_KEY_LENGTH = 300

  rate_limit to: 60, within: 1.minute, only: %i[update merge]

  def show
    list = BookmarkList.find_by(token: params[:token])
    return head :not_found if list.nil?

    render json: { token: list.token, keys: list.keys }
  end

  # Adds and removes keys. An unknown or missing token creates a fresh list,
  # so a first-time browser (or one whose list got lost) heals itself — the
  # client always adopts the returned token.
  def update
    list = BookmarkList.find_by(token: params[:token]) || BookmarkList.create!
    keys_param(:add).each { |key| list.bookmarks.find_or_create_by(event_key: key) }
    list.bookmarks.where(event_key: keys_param(:remove)).destroy_all

    render json: { token: list.token, keys: list.keys }
  end

  # Device sync: pour this browser's list into the one from the scanned
  # link, which both devices share from then on.
  def merge
    target = BookmarkList.find_by(token: params[:other])
    return head :not_found if target.nil?

    source = BookmarkList.find_by(token: params[:token])
    if source && source != target
      source.keys.each { |key| target.bookmarks.find_or_create_by(event_key: key) }
      source.destroy
    end

    render json: { token: target.token, keys: target.keys }
  end

  # Personal iCalendar feed: subscribing to it (webcal:// in Apple Calendar
  # etc.) keeps a calendar in sync with the bookmarked events.
  def calendar
    list = BookmarkList.find_by(token: params[:token])
    return head :not_found if list.nil?

    render plain: IcsCalendar.generate(list.events), content_type: "text/calendar"
  end

  def qr
    list = BookmarkList.find_by(token: params[:token])
    return head :not_found if list.nil?

    svg = RQRCode::QRCode.new(root_url(sync: list.token))
      .as_svg(module_size: 6, use_path: true, viewbox: true)
    render plain: svg, content_type: "image/svg+xml"
  end

  private

  def keys_param(name)
    Array(params[name]).first(MAX_KEYS_PER_REQUEST)
      .select { |key| key.is_a?(String) && key.present? && key.length <= MAX_KEY_LENGTH }
  end
end
