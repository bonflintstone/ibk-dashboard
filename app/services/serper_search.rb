# One Google search through the Serper API. `kind` is "search" for web
# results or "images" for pictures.
class SerperSearch
  ENDPOINT = "https://google.serper.dev".freeze

  class Declined < StandardError; end

  def self.call(kind, **parameters)
    response = HTTParty.post(
      "#{ENDPOINT}/#{kind}",
      headers: { "X-API-KEY" => ENV["SERPER_API_KEY"], "Content-Type" => "application/json" },
      body: { num: 10, **parameters }.to_json
    )
    raise Declined, "Serper answered HTTP #{response.code}" unless response.code == 200

    response.parsed_response
  end
end
