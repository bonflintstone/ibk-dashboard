require "resolv"
require "net/http"

# HTTP GET for URLs that come from visitors. The server sits on a Docker
# network next to other apps and accessories, so a plain fetch would let
# anyone read internal services through us (SSRF). Every hop — the URL and
# each redirect — must be http(s) on its default port and resolve only to
# public addresses, and the connection is pinned to the address that was
# checked, so a DNS answer cannot change between the check and the request.
class SafeFetch
  class Blocked < StandardError; end

  Response = Struct.new(:code, :body)

  MAX_REDIRECTS = 5
  ALLOWED_PORTS = { "http" => 80, "https" => 443 }.freeze

  # Everything that is not a public unicast address. IPAddr#private?,
  # #loopback? and #link_local? cover the common ranges; these are the rest.
  BLOCKED_RANGES = %w[
    0.0.0.0/8 100.64.0.0/10 192.0.0.0/24 192.0.2.0/24 198.18.0.0/15
    198.51.100.0/24 203.0.113.0/24 224.0.0.0/3
    ::/128 64:ff9b::/96 2001:db8::/32 ff00::/8
  ].map { |range| IPAddr.new(range) }.freeze

  def self.get(url, headers: {}, timeout: 15)
    uri = parse(url)

    (MAX_REDIRECTS + 1).times do
      response = request(uri, public_address(uri), headers, timeout)
      return Response.new(response.code.to_i, response.body) unless response.is_a?(Net::HTTPRedirection)

      location = response["location"].to_s
      raise Blocked, "Redirect without a location" if location.blank?

      uri = parse(URI.join(uri.to_s, location).to_s)
    end

    raise Blocked, "Too many redirects"
  rescue URI::InvalidURIError
    raise Blocked, "Unsupported URL"
  end

  def self.parse(url)
    uri = URI.parse(url.to_s)
    raise Blocked, "Unsupported URL" unless uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil?
    raise Blocked, "Unsupported port" unless uri.port == ALLOWED_PORTS[uri.scheme]

    uri
  end

  # The address to connect to: the host's first address, provided that every
  # address it resolves to is public.
  def self.public_address(uri)
    addresses = resolve(uri.hostname)
    raise Blocked, "Host does not resolve" if addresses.empty?
    raise Blocked, "Host is not public" unless addresses.all? { |address| public?(address) }

    addresses.first
  end

  def self.resolve(host)
    literal = IPAddr.new(host) rescue nil
    literal ? [ literal.to_s ] : Resolv.getaddresses(host)
  end

  def self.public?(address)
    ip = IPAddr.new(address)
    ip = ip.native if ip.ipv4_mapped?

    !(ip.loopback? || ip.private? || ip.link_local? || BLOCKED_RANGES.any? { |range| range.include?(ip) })
  rescue IPAddr::Error
    false
  end

  def self.request(uri, address, headers, timeout)
    http = Net::HTTP.new(uri.hostname, uri.port)
    http.ipaddr = address
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = timeout
    http.read_timeout = timeout
    http.request_get(uri.request_uri, headers)
  end
end
