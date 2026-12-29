module AdminAuthentication
  # Failed logins allowed per IP before further attempts are refused.
  MAX_FAILED_LOGINS = 10
  FAILED_LOGIN_WINDOW = 10.minutes

  def authenticate_admin!
    failures_key = "admin_login_failures:#{request.remote_ip}"
    if Rails.cache.read(failures_key).to_i >= MAX_FAILED_LOGINS
      head :too_many_requests
      return
    end

    authenticate_or_request_with_http_basic("ibk-dashboard admin") do |_username, password|
      correct = ENV["ADMIN_PASSWORD"].present? &&
        ActiveSupport::SecurityUtils.secure_compare(password, ENV["ADMIN_PASSWORD"])
      Rails.cache.increment(failures_key, 1, expires_in: FAILED_LOGIN_WINDOW) unless correct
      correct
    end
  end
end
