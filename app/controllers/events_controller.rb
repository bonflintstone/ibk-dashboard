class EventsController < ApplicationController
  after_action :track_visit, only: :index

  # Both actions cost Claude API calls (extraction, and the AI review of each
  # submission), so they are limited per IP on top of the captcha.
  rate_limit to: 5, within: 10.minutes, only: :extract, name: "extract", with: -> {
    render json: { error: "Zu viele Anfragen. Bitte versuche es später erneut." }, status: :too_many_requests
  }
  rate_limit to: 5, within: 10.minutes, only: :create, name: "create", with: -> {
    redirect_to root_path, flash: { alert: "Zu viele Einreichungen. Bitte versuche es später erneut." }
  }

  def index
    # filtering by organization happens client-side (events_controller.js)
    @events = Event
      .published
      .where(datetime: Date.today..)
      .order(datetime: :asc)
    @refetch_event = RefetchEvent.last
    # How many people have liked each event, keyed like Event#bookmark_key.
    @like_counts = Bookmark.group(:event_key).count
  end

  def feed
    @events = Event
      .published
      .where(datetime: Date.today..)
      .order(datetime: :asc)
  end

  def new
    @event = Event.new
  end

  # Fetches an event page and returns extracted form fields as JSON so the
  # submitter can review and correct them before submitting. The captcha is
  # checked before anything else — extraction burns Claude tokens.
  def extract
    unless captcha_passed?
      render json: { error: "Captcha-Prüfung fehlgeschlagen. Bitte versuche es erneut." }, status: :forbidden
      return
    end

    render json: ExtractEventFromLink.call(params[:link])
  rescue StandardError => error
    Rails.logger.warn("ExtractEventFromLink failed: #{error.class}: #{error.message}")
    render json: { error: "Konnte die Seite nicht auslesen. Bitte fülle die Felder manuell aus." }, status: :unprocessable_entity
  end

  def create
    unless captcha_passed?
      redirect_to root_path, flash: { alert: "Captcha-Prüfung fehlgeschlagen. Bitte versuche es erneut." }
      return
    end

    @event = Event.new(event_params.merge(source: :webform, organization: "Andere"))

    if @event.save
      ReviewEventJob.perform_later(@event)
      redirect_to root_path, flash: { notice: "Danke! Dein Event wird automatisch geprüft und ist gleich online." }
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  # How long a solved captcha stays valid for the rest of the submission flow,
  # and how many extract/create requests it covers in that time.
  CAPTCHA_SESSION_TTL = 1.hour
  CAPTCHA_SESSION_USES = 6

  # hCaptcha tokens are single-use: extract consumes the token, so the
  # successful check is remembered in the session and create passes without
  # the submitter having to solve a second captcha.
  def captcha_passed?
    return true if captcha_pass_usable?
    return false unless Hcaptcha.verify?(params["h-captcha-response"], remote_ip: request.remote_ip)

    session[:captcha_verified_at] = Time.current.to_i
    session[:captcha_pass] = SecureRandom.hex(16)
    count_captcha_use
    true
  end

  # The session lives in a cookie the client can replay, so the uses of a
  # solved captcha are counted on the server, under a random id.
  def captcha_pass_usable?
    verified_at = session[:captcha_verified_at]
    return false if verified_at.blank? || session[:captcha_pass].blank?
    return false unless Time.zone.at(verified_at) > CAPTCHA_SESSION_TTL.ago

    uses = count_captcha_use
    uses.nil? || uses <= CAPTCHA_SESSION_USES # nil: a cache store without counters (test)
  end

  def count_captcha_use
    Rails.cache.increment("captcha_pass:#{session[:captcha_pass]}", 1, expires_in: CAPTCHA_SESSION_TTL)
  end

  def track_visit
    Visit.track(request)
  rescue StandardError => error
    Rails.logger.warn("Visit tracking failed: #{error.class}: #{error.message}")
  end

  def event_params
    params.require(:event).permit(:datetime, :location, :name, :link, :description, :organization)
  end
end
