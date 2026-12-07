require "minknow"

module MinknowTui
  class ConnectionConfig < Minknow::ConnectionConfig
    class InvalidCAPath < ArgumentError; end

    class DefaultCAError < OpenSSL::Error; end

    def channel : GRPC::Channel
      channel(endpoint_config: endpoint_config)
    end

    def channel(*, endpoint_config : GRPC::EndpointConfig) : GRPC::Channel
      unless tls? && discover_local_ca?
        return GRPC::Channel.new(address, tls_context: tls_context, endpoint_config: endpoint_config)
      end

      # Select the CA during transport setup, before sending any RPC or metadata.
      factory = ->(host : String, port : Int32, tls : Bool, _context : OpenSSL::SSL::Context::Client?, settings : GRPC::EndpointConfig) do
        deadline = Time.instant + (settings.connect_timeout || GRPC::Transport::Http2ClientConnection::DEFAULT_CONNECT_TIMEOUT)
        with_tls_context do |context|
          remaining = deadline - Time.instant
          raise GRPC::ConnectionError.new("connection timed out during MinKNOW CA discovery") if remaining <= Time::Span.zero
          attempt = settings.dup
          attempt.connect_timeout = remaining
          GRPC::Transport::Http2ClientConnection.new(host, port, tls, context, attempt).as(GRPC::Transport::ClientTransport)
        end
      end
      GRPC::Channel.new(address, endpoint_config: endpoint_config, transport_factory: factory)
    end

    def with_tls_context(& : OpenSSL::SSL::Context::Client? -> T) : T forall T
      return yield tls_context unless tls? && discover_local_ca?
      paths = default_ca_certificate_paths.select { |path| File.file?(path) }
      return yield tls_context if paths.empty?

      # Independently verify each candidate. A single OpenSSL store can stop
      # at the wrong issuer when two CA certificates have the same subject.
      failures = [] of String
      paths.each do |path|
        context = tls_context || raise "TLS context is required for CA discovery"
        begin
          context.ca_certificates = path
        rescue ex : OpenSSL::Error
          failures << "#{path} (load): #{ex.message}"
          next
        end

        begin
          return yield context
        rescue ex : OpenSSL::SSL::Error
          raise ex if !ex.error.ssl? || ex.underlying_eof?
          failures << "#{path} (handshake): #{ex.message}"
        end
      end

      raise DefaultCAError.new("No MinKNOW CA candidate succeeded: #{failures.join("; ")}", fetched: true)
    end

    def tls_ca_source : String
      if explicit = explicit_ca_path
        "MINKNOW_TRUSTED_CA #{explicit.inspect}"
      elsif discover_local_ca?
        "system trust store and MinKNOW CA candidates #{default_ca_certificate_paths.join(", ")}"
      else
        "system trust store"
      end
    end

    private def explicit_ca_path : String?
      ca_certificate_path || ENV["MINKNOW_TRUSTED_CA"]?
    end

    # The shard loads the explicit CA while configuring TLS. Automatic
    # discovery is separate so one local CA file cannot shadow another.
    private def resolved_ca_certificate_path : String?
      return unless explicit = explicit_ca_path
      raise InvalidCAPath.new("MINKNOW_TRUSTED_CA is not a certificate file path: #{explicit.inspect}") unless File.file?(explicit)
      explicit
    end

    private def discover_local_ca? : Bool
      return false if explicit_ca_path
      return false unless {"localhost", "127.0.0.1", "::1", "[::1]"}.includes?(host.downcase)
      !{"0", "false", "no"}.includes?(ENV["MINKNOW_AUTO_DETECT_CA"]?.try(&.downcase))
    end
  end
end
