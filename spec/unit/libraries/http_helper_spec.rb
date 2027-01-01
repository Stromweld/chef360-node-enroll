# frozen_string_literal: true

require 'spec_helper'
require 'openssl'
require 'stringio'

describe HTTPHelper do
  def self_signed(cn)
    key = OpenSSL::PKey::RSA.new(2048)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=#{cn}")
    cert.public_key = key.public_key
    cert.not_before = Time.now - 60
    cert.not_after = Time.now + 3600
    cert.sign(key, OpenSSL::Digest.new('SHA256'))
    cert
  end

  let(:uri) { URI.parse('https://chef360.example.com:31000/x') }
  let(:tmpdir) { Dir.mktmpdir('trusted_certs') }
  let(:cert) { self_signed('spec-trusted') }

  around do |ex|
    saved = Chef::Config[:trusted_certs_dir]
    Chef::Config[:trusted_certs_dir] = tmpdir
    ex.run
    Chef::Config[:trusted_certs_dir] = saved
    FileUtils.rm_rf(tmpdir)
  end

  describe 'verify mode' do
    [:verify_peer, 'verify_peer'].each do |mode|
      it "uses VERIFY_PEER for #{mode.inspect}" do
        expect(described_class.send(:build_http, uri, mode).verify_mode).to eq(OpenSSL::SSL::VERIFY_PEER)
      end
    end

    [:verify_none, 'verify_none', nil].each do |mode|
      it "uses VERIFY_NONE for #{mode.inspect}" do
        http = described_class.send(:build_http, uri, mode)
        expect(http.verify_mode).to eq(OpenSSL::SSL::VERIFY_NONE)
        expect(http.cert_store).to be_nil
      end
    end
  end

  describe 'cert store' do
    def trusted?(store, c)
      ctx = OpenSSL::X509::StoreContext.new(store, c, [])
      ctx.verify
    end

    it 'includes certs from Chef::Config[:trusted_certs_dir] (.crt and .pem)' do
      File.write(File.join(tmpdir, 'a.crt'), cert.to_pem)
      other = self_signed('spec-other')
      File.write(File.join(tmpdir, 'b.pem'), other.to_pem)
      store = described_class.send(:build_cert_store)
      expect(trusted?(store, cert)).to be true
      expect(trusted?(store, other)).to be true
      expect(trusted?(store, self_signed('spec-untrusted'))).to be false
    end

    it 'skips a bad file with a warning and still loads good ones' do
      File.write(File.join(tmpdir, 'bad.crt'), 'not a certificate')
      File.write(File.join(tmpdir, 'good.crt'), cert.to_pem)
      expect(Chef::Log).to receive(:warn).with(/bad\.crt/)
      store = nil
      expect { store = described_class.send(:build_cert_store) }.not_to raise_error
      expect(trusted?(store, cert)).to be true
    end

    it 'adds the root_ca property' do
      store = described_class.send(:build_cert_store, cert.to_pem)
      expect(trusted?(store, cert)).to be true
    end

    it 'does not raise for an invalid root_ca' do
      expect(Chef::Log).to receive(:warn).with(/root_ca/)
      expect { described_class.send(:build_cert_store, 'garbage') }.not_to raise_error
    end

    it 'works without a trusted_certs_dir' do
      Chef::Config[:trusted_certs_dir] = nil
      expect { described_class.send(:build_cert_store) }.not_to raise_error
    end
  end

  describe 'request retries' do
    let(:url) { 'https://chef360.example.com:31000/api/x?secret=abc' }
    let(:http) { instance_double(Net::HTTP) }
    let(:sleeps) { [] }

    def resp(klass, code, msg, body = '{"ok":true}')
      r = klass.new('1.1', code, msg)
      allow(r).to receive(:body).and_return(body)
      r
    end

    before do
      allow(described_class).to receive(:build_http).and_return(http)
      allow(described_class).to receive(:sleep_for) { |s| sleeps << s }
    end

    it 're-sends a fresh request after a 503 and returns the later success' do
      requests = []
      allow(http).to receive(:request) do |req|
        requests << req
        requests.size == 1 ? resp(Net::HTTPServiceUnavailable, '503', 'Service Unavailable') : resp(Net::HTTPOK, '200', 'OK')
      end
      expect(described_class.http_request(url, { a: 1 }, 'post', 'tok')).to eq('ok' => true)
      expect(requests.size).to eq(2)
      expect(requests.map(&:object_id).uniq.size).to eq(2)
      expect(requests.last.body).to eq('{"a":1}')
      expect(requests.last['Authorization']).to eq('Bearer tok')
      expect(sleeps.size).to eq(1)
    end

    it 'retries 429' do
      n = 0
      allow(http).to receive(:request) { (n += 1) == 1 ? resp(Net::HTTPTooManyRequests, '429', 'Too Many Requests') : resp(Net::HTTPOK, '200', 'OK') }
      expect(described_class.http_request(url, {}, 'put')).to eq('ok' => true)
      expect(n).to eq(2)
    end

    it 'retries network errors' do
      n = 0
      allow(http).to receive(:request) do
        n += 1
        raise Errno::ECONNRESET if n == 1
        raise Net::ReadTimeout if n == 2

        resp(Net::HTTPOK, '200', 'OK')
      end
      expect(described_class.http_request(url, {}, 'post')).to eq('ok' => true)
      expect(n).to eq(3)
    end

    it 'gives up after 3 attempts on repeated 503' do
      expect(http).to receive(:request).exactly(3).times.and_return(resp(Net::HTTPServiceUnavailable, '503', 'Service Unavailable'))
      expect { described_class.http_request(url, {}, 'post') }.to raise_error(/Failed after 3 attempts.*503/)
      expect(sleeps.size).to eq(2)
    end

    it 'gives up after 3 attempts on repeated network errors' do
      expect(http).to receive(:request).exactly(3).times.and_raise(SocketError)
      expect { described_class.http_request(url, {}, 'post') }.to raise_error(/Failed after 3 attempts.*SocketError/)
    end

    [['404', Net::HTTPNotFound, 'Not Found'], ['401', Net::HTTPUnauthorized, 'Unauthorized']].each do |code, klass, msg|
      it "does not retry a #{code}" do
        expect(http).to receive(:request).once.and_return(resp(klass, code, msg, 'secret-body-content'))
        expect { described_class.http_request(url, {}, 'post') }
          .to raise_error(RuntimeError) { |e|
            expect(e.message).to include(code, msg, 'POST', '/api/x')
            expect(e.message).not_to include('secret')
          }
        expect(sleeps).to be_empty
      end
    end

    it 'does not retry an SSL error' do
      expect(http).to receive(:request).once.and_raise(OpenSSL::SSL::SSLError, 'certificate verify failed')
      expect { described_class.http_request(url, {}, 'post') }.to raise_error(/TLS error/)
      expect(sleeps).to be_empty
    end

    it 'retries the login and jwt calls of get_new_access_token' do
      bodies = ['{"item":{"oauthCode":"c"}}', '{"item":{"accessToken":"a","refreshToken":"r"}}']
      calls = 0
      allow(http).to receive(:request) do
        calls += 1
        calls == 1 ? resp(Net::HTTPBadGateway, '502', 'Bad Gateway') : resp(Net::HTTPOK, '200', 'OK', bodies.shift)
      end
      expect(described_class.get_new_access_token('ak', 'sk', 'https://h', '443', :verify_none)).to eq(%w(a r))
      expect(calls).to eq(3)
    end
  end

  describe 'timeouts' do
    it 'sets open, read and write timeouts' do
      http = described_class.send(:build_http, uri, :verify_none)
      expect(http.open_timeout).to eq(described_class::OPEN_TIMEOUT)
      expect(http.read_timeout).to eq(described_class::READ_TIMEOUT)
      expect(http.write_timeout).to eq(described_class::WRITE_TIMEOUT)
    end
  end

  describe 'logging' do
    it 'never logs response bodies, headers, query strings, only method/host/path/status' do
      logged = []
      %i(debug info warn error fatal).each do |lvl|
        allow(Chef::Log).to receive(lvl) { |msg = nil, &blk| logged << (msg || blk&.call).to_s }
      end
      body = '{"privateCert":"-----BEGIN PRIVATE KEY-----abc","accessToken":"jwt.jwt.jwt"}'
      response = Net::HTTPOK.new('1.1', '200', 'OK')
      allow(response).to receive(:body).and_return(body)
      http = instance_double(Net::HTTP, request: response)
      allow(described_class).to receive(:build_http).and_return(http)
      described_class.http_request('https://h/api?token=qqq', {}, 'post', 'bearer-secret')
      all = logged.join("\n")
      expect(all).not_to include('BEGIN PRIVATE KEY')
      expect(all).not_to include('jwt.jwt.jwt')
      expect(all).not_to include('qqq')
      expect(all).not_to include('bearer-secret')
      expect(all).to include('200')
    end
  end
end
