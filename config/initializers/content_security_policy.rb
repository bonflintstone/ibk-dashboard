# Be sure to restart your server when you modify this file.

# Content Security Policy for the public pages. Scripts are our own importmap
# modules (the inline importmap tags carry a nonce) plus the hCaptcha widget
# on the event form; nothing else may run, which also disarms a javascript:
# link or injected markup should one ever get through.
Rails.application.configure do
  hcaptcha = [ "https://hcaptcha.com", "https://*.hcaptcha.com" ]

  config.content_security_policy do |policy|
    policy.default_src :self
    policy.script_src  :self, *hcaptcha
    # Inline styles: Turbo's progress bar, hCaptcha and element styles set by
    # our own controllers.
    policy.style_src   :self, :unsafe_inline, *hcaptcha
    policy.img_src     :self, :data, :https
    policy.font_src    :self, :data
    policy.connect_src :self, *hcaptcha
    policy.frame_src   *hcaptcha
    policy.object_src  :none
    policy.base_uri    :self
    policy.form_action :self
    policy.frame_ancestors :none
  end

  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]
end

# The admin UI (RailsAdmin) ships its own inline scripts and loads modules
# from a CDN. It sits behind the admin password, so it is left without a
# policy. The jobs dashboard opts out the same way in AdminBaseController.
Rails.application.config.to_prepare do
  RailsAdmin::ApplicationController.content_security_policy false
end
