# frozen_string_literal: true

require 'net/http'
require 'json'
require 'openssl'
require 'chef/util/path_helper'

module HTTPHelper
  OPEN_TIMEOUT = 10
  READ_TIMEOUT = 60
  WRITE_TIMEOUT = 60
  MAX_ATTEMPTS = 3
  RETRY_BASE_DELAY = 2
  RETRYABLE_ERRORS = [
    SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
    Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout
  ].freeze

  class << self
    # Function to get a new access token using a refresh token
    # Helper function to create a new access token from provided access_key and secret_key
    def get_new_access_token(access_key, secret_key, chef_platform_url, api_port, ssl_mode, root_ca = nil)
      base = "#{chef_platform_url}:#{api_port}/platform/user-accounts/v1/user/api-token"

      login = { 'accessKey' => access_key, 'secretKey' => secret_key, 'state' => 'random-string' }
      data = JSON.parse(post_json("#{base}/login", login, ssl_mode, root_ca).body)
      oauth_code = data['item']['oauthCode']

      jwt = { 'oauthCode' => oauth_code, 'state' => 'random-string' }
      data = JSON.parse(post_json("#{base}/jwt", jwt, ssl_mode, root_ca).body)
      [data['item']['accessToken'], data['item']['refreshToken']]
    end

    def http_request(url, payload, http_method, access_token = nil, ssl_mode = :verify_none, root_ca = nil)
      uri = URI.parse(url)
      build_request = lambda do
        request = http_method == 'put' ? Net::HTTP::Put.new(uri.request_uri) : Net::HTTP::Post.new(uri.request_uri)
        request['Content-Type'] = 'application/json'
        request['Authorization'] = "Bearer #{access_token}" if access_token
        request.body = payload.to_json
        request
      end
      JSON.parse(request_with_retries(uri, build_request, ssl_mode, root_ca).body)
    end

    # Accepts a Symbol or String (the resource property is a Symbol).
    def verify_peer?(ssl_mode)
      ssl_mode.to_s == 'verify_peer'
    end

    # Certificate store for :verify_peer, built like chef-client's own HTTPS
    # (Chef::HTTP::DefaultSSLPolicy#set_custom_certs): system default paths plus
    # every *.crt / *.pem in Chef::Config[:trusted_certs_dir], plus the optional root_ca.
    # An unreadable/invalid cert file is skipped with a warning, never raised.
    def build_cert_store(root_ca = nil)
      store = OpenSSL::X509::Store.new
      store.set_default_paths
      dir = Chef::Config[:trusted_certs_dir]
      if dir && !dir.to_s.empty?
        pattern = ::File.join(Chef::Util::PathHelper.escape_glob_dir(dir), '*.{crt,pem}')
        Dir.glob(pattern).sort.each do |file|
          add_cert_pem(store, ::File.binread(file), file)
        rescue StandardError => e
          Chef::Log.warn("Skipping trusted cert #{file}: #{e.class}")
        end
      end
      add_cert_pem(store, root_ca, 'root_ca property') if root_ca && !root_ca.to_s.strip.empty?
      store
    end

    # A PEM file may hold a bundle, so add each certificate in it.
    def add_cert_pem(store, pem, origin)
      certs = pem.to_s.scan(/-----BEGIN CERTIFICATE-----.+?-----END CERTIFICATE-----/m)
      raise OpenSSL::X509::CertificateError, 'no certificate found' if certs.empty?

      certs.each do |c|
        store.add_cert(OpenSSL::X509::Certificate.new(c))
      rescue OpenSSL::X509::StoreError => e
        raise unless e.message.include?('already in hash table') # duplicate is harmless
      end
    rescue OpenSSL::X509::CertificateError => e
      Chef::Log.warn("Skipping cert from #{origin}: #{e.class}")
    end

    def build_http(uri, ssl_mode, root_ca = nil)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == 'https')
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      http.write_timeout = WRITE_TIMEOUT
      if verify_peer?(ssl_mode)
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER
        http.cert_store = build_cert_store(root_ca)
      else
        http.verify_mode = OpenSSL::SSL::VERIFY_NONE
      end
      http
    end

    # GET a small text document (e.g. the bundled-tools `latest` version file) and return its body.
    # Same timeouts, retries and error handling as http_request; nothing is written to disk.
    def get_text(url, ssl_mode = :verify_none, root_ca = nil)
      uri = URI.parse(url)
      request_with_retries(uri, -> { Net::HTTP::Get.new(uri.request_uri) }, ssl_mode, root_ca).body.to_s
    end

    def post_json(url, payload, ssl_mode, root_ca)
      uri = URI.parse(url)
      build_request = lambda do
        request = Net::HTTP::Post.new(uri.request_uri, { 'Content-Type' => 'application/json' })
        request.body = payload.to_json
        request
      end
      request_with_retries(uri, build_request, ssl_mode, root_ca)
    end

    # Sends the request (rebuilt and re-sent on every attempt) and returns the successful response.
    # Retries network errors and 5xx/429 responses up to MAX_ATTEMPTS with a short backoff. Other
    # 4xx responses and TLS errors fail immediately. Only method, path (no query), status and the
    # HTTP reason phrase are logged or raised: never headers or bodies.
    def request_with_retries(uri, build_request, ssl_mode, root_ca = nil)
      attempts = 0
      loop do
        attempts += 1
        request = build_request.call
        label = "#{request.method} #{uri.host}#{uri.path}"
        begin
          response = build_http(uri, ssl_mode, root_ca).request(request)
        rescue OpenSSL::SSL::SSLError => e
          Chef::Log.fatal("TLS error for #{label}: #{e.class}")
          raise "TLS error for #{label}: #{e.message}"
        rescue *RETRYABLE_ERRORS => e
          raise_after_retries(label, attempts, e.class.to_s) if attempts >= MAX_ATTEMPTS
          backoff(label, attempts, e.class.to_s)
          next
        end

        case response
        when Net::HTTPSuccess
          Chef::Log.debug("HTTP #{response.code} from #{label}")
          return response
        when Net::HTTPServerError, Net::HTTPTooManyRequests
          Chef::Log.error("HTTP Error: #{response.code} #{response.message} for #{label}")
          raise_after_retries(label, attempts, "HTTP #{response.code} #{response.message}") if attempts >= MAX_ATTEMPTS
          backoff(label, attempts, "HTTP #{response.code}")
        else
          Chef::Log.fatal("HTTP Error: #{response.code} #{response.message} for #{label}")
          raise "HTTP #{response.code} #{response.message} for #{label} (not retried)"
        end
      end
    end

    def raise_after_retries(label, attempts, reason)
      Chef::Log.fatal("#{label} failed after #{attempts} attempts (#{reason})")
      raise "Failed after #{attempts} attempts: #{reason} for #{label}"
    end

    def backoff(label, attempts, reason)
      delay = RETRY_BASE_DELAY * (2**(attempts - 1))
      Chef::Log.warn("#{label} failed (#{reason}). Retrying in #{delay}s (attempt #{attempts} of #{MAX_ATTEMPTS})")
      sleep_for(delay)
    end

    # Separate method so specs can stub the wait.
    def sleep_for(seconds)
      sleep(seconds)
    end
  end
end
