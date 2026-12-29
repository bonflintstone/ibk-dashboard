require "rails_helper"

RSpec.describe SafeFetch do
  def http_response(klass, code, body: "", location: nil)
    klass.new("1.1", code, "").tap do |response|
      response["location"] = location if location
      allow(response).to receive(:body).and_return(body)
    end
  end

  let(:ok) { http_response(Net::HTTPOK, "200", body: "hello") }

  before do
    allow(Resolv).to receive(:getaddresses).and_return([ "93.184.216.34" ])
    allow(SafeFetch).to receive(:request).and_return(ok)
  end

  it "fetches a public page, pinned to the address that was checked" do
    response = SafeFetch.get("https://example.test/page")

    expect(response).to have_attributes(code: 200, body: "hello")
    expect(SafeFetch).to have_received(:request).with(URI("https://example.test/page"), "93.184.216.34", {}, 15)
  end

  [
    "http://127.0.0.1/", "http://localhost/", "http://10.0.0.5/", "http://172.18.0.3/",
    "http://192.168.1.1/", "http://169.254.169.254/latest/meta-data", "http://[::1]/",
    "http://[::ffff:127.0.0.1]/", "http://[fd00::1]/", "http://0.0.0.0/", "http://100.64.0.1/"
  ].each do |url|
    it "refuses #{url}" do
      allow(Resolv).to receive(:getaddresses).with("localhost").and_return([ "127.0.0.1" ])

      expect { SafeFetch.get(url) }.to raise_error(SafeFetch::Blocked)
      expect(SafeFetch).not_to have_received(:request)
    end
  end

  it "refuses a public name that resolves to an internal address" do
    allow(Resolv).to receive(:getaddresses).with("bugsink.attacker.test").and_return([ "93.184.216.34", "172.18.0.3" ])

    expect { SafeFetch.get("https://bugsink.attacker.test/") }.to raise_error(SafeFetch::Blocked, /not public/)
    expect(SafeFetch).not_to have_received(:request)
  end

  it "refuses other schemes, ports and credentials in the URL" do
    [ "ftp://example.test/", "file:///etc/passwd", "http://example.test:8000/", "https://user:pw@example.test/" ].each do |url|
      expect { SafeFetch.get(url) }.to raise_error(SafeFetch::Blocked)
    end
    expect(SafeFetch).not_to have_received(:request)
  end

  it "follows a redirect to another public host" do
    redirect = http_response(Net::HTTPFound, "302", location: "/moved")
    allow(SafeFetch).to receive(:request).and_return(redirect, ok)

    expect(SafeFetch.get("https://example.test/")).to have_attributes(code: 200, body: "hello")
    expect(SafeFetch).to have_received(:request).with(URI("https://example.test/moved"), anything, anything, anything)
  end

  it "refuses a redirect to an internal address" do
    redirect = http_response(Net::HTTPFound, "302", location: "http://172.18.0.3:8000/")
    allow(SafeFetch).to receive(:request).and_return(redirect)

    expect { SafeFetch.get("https://example.test/") }.to raise_error(SafeFetch::Blocked)
    expect(SafeFetch).to have_received(:request).once
  end

  it "gives up on a redirect loop" do
    redirect = http_response(Net::HTTPFound, "302", location: "https://example.test/again")
    allow(SafeFetch).to receive(:request).and_return(redirect)

    expect { SafeFetch.get("https://example.test/") }.to raise_error(SafeFetch::Blocked, /Too many redirects/)
  end
end
