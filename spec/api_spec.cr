require "spec"
require "file/tempfile"
require "./support/tls_fixtures"
require "../src/minknow_tui/api"

private class TestCAConfig < MinknowTui::ConnectionConfig
  property ca_paths = [] of String

  private def default_ca_certificate_paths : Array(String)
    ca_paths
  end
end

private def with_ca_environment(trusted_ca : String? = nil, auto_detect : String? = nil, &)
  previous_ca = ENV["MINKNOW_TRUSTED_CA"]?
  previous_auto = ENV["MINKNOW_AUTO_DETECT_CA"]?
  ENV["MINKNOW_TRUSTED_CA"] = trusted_ca
  ENV["MINKNOW_AUTO_DETECT_CA"] = auto_detect
  yield
ensure
  ENV["MINKNOW_TRUSTED_CA"] = previous_ca
  ENV["MINKNOW_AUTO_DETECT_CA"] = previous_auto
end

private def tls_fixtures : TestTLSFixtures
  TestTLSFixtures.instance
end

private def connect_test_tls(config : MinknowTui::ConnectionConfig) : String?
  config.with_tls_context do |context|
    handshake_test_tls(context || raise("test requires TLS"), config.host)
  end
end

private def handshake_test_tls(client_context : OpenSSL::SSL::Context::Client, hostname : String) : String?
  server_context = OpenSSL::SSL::Context::Server.new
  server_context.certificate_chain = tls_fixtures.server_cert
  server_context.private_key = tls_fixtures.server_key
  server_context.alpn_protocol = "h2"

  UNIXSocket.pair do |client, server|
    done = Channel(Nil).new(1)
    spawn do
      server.read_timeout = 2.seconds
      server.write_timeout = 2.seconds
      OpenSSL::SSL::Socket::Server.open(server, server_context) do |socket|
        socket.puts "verified"
        socket.flush
      end
    rescue OpenSSL::SSL::Error | IO::Error
      # The client can reject the certificate before the server completes TLS.
    ensure
      server.close
      done.send(nil)
    end

    begin
      client.read_timeout = 2.seconds
      client.write_timeout = 2.seconds
      OpenSSL::SSL::Socket::Client.open(client, client_context, hostname: hostname) do |socket|
        socket.alpn_protocol.should eq("h2")
        socket.gets
      end
    ensure
      client.close
      done.receive
    end
  end
end

describe MinknowTui::ConnectionConfig do
  it "verifies TLS with either default path even when both CAs have the same subject" do
    with_ca_environment do
      config = TestCAConfig.new(host: "localhost")
      {[tls_fixtures.ca_a, tls_fixtures.ca_b], [tls_fixtures.ca_b, tls_fixtures.ca_a]}.each do |paths|
        config.ca_paths = paths
        connect_test_tls(config).should eq("verified")
      end
    end
  end

  it "does not let a malformed certificate stop discovery of a usable CA" do
    File.tempfile("minknow-invalid-ca") do |file|
      with_ca_environment do
        config = TestCAConfig.new(host: "localhost")
        config.ca_paths = [file.path, tls_fixtures.ca_b]
        connect_test_tls(config).should eq("verified")
      end
    end
  end

  it "rejects a server untrusted by either candidate and a trusted server with a different hostname" do
    with_ca_environment do
      config = TestCAConfig.new(host: "localhost")
      config.ca_paths = [tls_fixtures.ca_a, tls_fixtures.ca_a]
      error = expect_raises(MinknowTui::ConnectionConfig::DefaultCAError) { connect_test_tls(config) }
      error.message.to_s.should contain("#{tls_fixtures.ca_a} (handshake)")

      config = TestCAConfig.new(host: "127.0.0.1")
      config.ca_paths = [tls_fixtures.ca_a, tls_fixtures.ca_b]
      error = expect_raises(MinknowTui::ConnectionConfig::DefaultCAError) { connect_test_tls(config) }
      error.message.to_s.should contain("#{tls_fixtures.ca_b} (handshake)")
    end
  end

  it "does not fall back to a matching default CA if the explicit CA does not verify the peer" do
    with_ca_environment(trusted_ca: tls_fixtures.ca_a) do
      config = TestCAConfig.new(host: "localhost")
      config.ca_paths = [tls_fixtures.ca_b]
      expect_raises(OpenSSL::SSL::Error) { connect_test_tls(config) }
    end
  end

  it "does not try additional CAs on non-TLS transport failures" do
    with_ca_environment do
      config = TestCAConfig.new(host: "localhost")
      config.ca_paths = [tls_fixtures.ca_a, tls_fixtures.ca_b]
      attempts = 0
      expect_raises(GRPC::ConnectionError, "TCP connection failed") do
        config.with_tls_context do
          attempts += 1
          raise GRPC::ConnectionError.new("TCP connection failed")
        end
      end
      attempts.should eq(1)
    end
  end

  it "selects the matching CA during gRPC transport setup" do
    listener = TCPServer.new("127.0.0.1", 0)
    port = listener.local_address.port
    listener.close

    server = GRPC::Server.new
    server.enable_health_checking
    server.use_tls(cert: tls_fixtures.server_cert, key: tls_fixtures.server_key)
    server.bind("127.0.0.1:#{port}")
    server.start

    with_ca_environment do
      config = TestCAConfig.new(host: "localhost", port: port)
      config.ca_paths = [tls_fixtures.ca_a, tls_fixtures.ca_b]
      channel = config.channel
      client = Grpc::Health::V1::Health::Client.new(channel)
      reply = client.check(Grpc::Health::V1::HealthCheckRequest.new, GRPC::ClientContext.new(deadline: 2.seconds))
      reply.status.should eq(Grpc::Health::V1::HealthCheckResponse::ServingStatus::SERVING)
    ensure
      channel.try(&.close)
    end
  ensure
    server.try(&.stop)
  end

  it "loads an existing default CA only for loopback hosts with discovery enabled" do
    File.tempfile("minknow-invalid-ca") do |file|
      with_ca_environment do
        {"localhost", "127.0.0.1", "::1", "[::1]"}.each do |host|
          local = TestCAConfig.new(host: host)
          local.ca_paths = [file.path]
          # An empty file fails to load if passed to OpenSSL.
          error = expect_raises(MinknowTui::ConnectionConfig::DefaultCAError, /SSL_CTX_load_verify_locations/) do
            local.with_tls_context { |context| context }
          end
          error.message.to_s.should contain(file.path)
          local.tls_ca_source.should contain(file.path)
        end

        remote = TestCAConfig.new(host: "minion.example")
        remote.ca_paths = [file.path]
        remote.with_tls_context { |context| context.try(&.verify_mode) }.should eq(OpenSSL::SSL::VerifyMode::PEER)
        remote.tls_ca_source.should eq("system trust store")
      end

      with_ca_environment(auto_detect: "false") do
        local = TestCAConfig.new(host: "localhost")
        local.ca_paths = [file.path]
        local.with_tls_context { |context| context.try(&.verify_mode) }.should eq(OpenSSL::SSL::VerifyMode::PEER)
      end
    end
  end

  it "honors an explicit CA for remote and derived connections with discovery disabled" do
    File.tempfile("minknow-invalid-ca") do |file|
      with_ca_environment(trusted_ca: file.path, auto_detect: "false") do
        config = MinknowTui::ConnectionConfig.new(host: "minion.example")
        expect_raises(OpenSSL::Error, /SSL_CTX_load_verify_locations/) { config.tls_context }
        expect_raises(OpenSSL::Error, /SSL_CTX_load_verify_locations/) { config.with_port(9502).tls_context }
      end
    end
  end

  it "reports an invalid explicit CA path rather than falling back" do
    File.tempfile("minknow-invalid-ca") do |file|
      with_ca_environment(trusted_ca: "#{file.path}/ca.crt") do
        config = TestCAConfig.new(host: "localhost")
        config.ca_paths = [file.path]
        error = expect_raises(MinknowTui::ConnectionConfig::InvalidCAPath) { config.tls_context }
        MinknowTui::Api.failure(error).should contain("MINKNOW_TRUSTED_CA")
      end
    end
  end
end

describe MinknowTui::Decode do
  it "formats Manager and Instance disk responses identically and preserves low-space alerts" do
    {MinknowApi::Manager::FilesystemDiskSpaceInfo, MinknowApi::Instance::FilesystemDiskSpaceInfo}.each do |type|
      disk = type.new
      disk.filesystem_id = "data\e[31m"
      disk.bytes_available = 1000_u64
      disk.bytes_capacity = 2000_u64
      disk.recommend_alert = true
      other = type.new
      other.filesystem_id = "archive"
      other.bytes_available = 2000_u64
      other.bytes_capacity = 4000_u64
      MinknowTui::Decode.disk_space([disk, other]).should eq("data[31m: 1.00 kB free / 2.00 kB [LOW SPACE]\narchive: 2.00 kB free / 4.00 kB")
    end
    MinknowTui::Decode.disk_space([] of MinknowApi::Manager::FilesystemDiskSpaceInfo).should be_empty
  end

  it "falls back to the protocol kit tag and preserves an explicit user kit" do
    raw = MinknowApi::Protocol::ProtocolRunInfo.new
    raw.meta_info = MinknowApi::Protocol::ProtocolInfo.new.tap do |info|
      info.tags["kit"] = MinknowApi::Protocol::ProtocolInfo::TagValue.new.tap(&.string_value=("SQK-LSK114"))
    end
    MinknowTui::Decode.run(raw).kit.should eq("SQK-LSK114")
    raw.user_info = MinknowApi::Protocol::ProtocolRunUserInfo.new.tap do |user|
      user.kit_info = MinknowApi::Protocol::KitInfo.new.tap(&.sequencing_kit=("SQK-RBK114-96"))
    end
    MinknowTui::Decode.run(raw).kit.should eq("SQK-RBK114-96")
    raw.user_info.try(&.kit_info).try(&.sequencing_kit=(""))
    MinknowTui::Decode.run(raw).kit.should eq("SQK-LSK114")
    raw.meta_info = nil
    MinknowTui::Decode.run(raw).kit.should be_empty
  end

  it "supports old phases and distinguishes absent output paths from explicitly empty paths" do
    raw = MinknowApi::Protocol::ProtocolRunInfo.new
    raw.run_id = "run"
    raw.phase = Proto::OpenEnum(MinknowApi::Protocol::ProtocolPhase).new(999)
    raw.output_path = "/old/path"
    decoded = MinknowTui::Decode.run(raw)
    decoded.phase.should eq("Unknown(999)")
    decoded.output.should eq("/old/path")
    raw.reported_output_path = ""
    MinknowTui::Decode.run(raw).output.should eq("")
    first = MinknowApi::Protocol::ProtocolPhaseSnapshot.new
    first.phase = Proto::OpenEnum(MinknowApi::Protocol::ProtocolPhase).new(1000)
    first.timestamp = Google::Protobuf::Timestamp.new.tap(&.seconds=(100_i64))
    raw.phase_history = [first]
    MinknowTui::Decode.run(raw).phase.should eq("Unknown(1000)")
  end

  it "keeps acquired reads, basecall counts and basecalled/estimated bases separate" do
    raw = MinknowApi::Acquisition::AcquisitionYieldSummary.new
    raw.read_count = 10_i64
    raw.basecalled_pass_read_count = 12_i64
    raw.basecalled_pass_bases = 100_i64
    raw.estimated_selected_bases = 150_i64
    metrics = MinknowTui::Metrics.new
    MinknowTui::Decode.summary(metrics, raw)
    metrics.reads.should eq(10)
    metrics.pass_calls.should eq(12)
    metrics.pass_bases.should eq(100)
    metrics.estimated_bases.should eq(150)
    metrics.basecalling_enabled = false
    MinknowTui::Decode.summary(metrics, raw)
    metrics.pass_bases.should be_nil
    metrics.processed.should be_nil
    metrics.reads.should eq(10)
  end
end

describe MinknowTui::Api do
  it "formats an IPv6 manager endpoint unambiguously" do
    store = MinknowTui::Store.new
    MinknowTui::Api.new(store, MinknowTui::Options.new(["--host", "::1", "--port", "9501"]))
    store.endpoint.should eq("[::1]:9501")
  end

  it "checks stream trailer status rather than assuming successful enumeration" do
    expect_raises(GRPC::StatusError) { MinknowTui::Api.check_status(GRPC::Status.unimplemented) }
    MinknowTui::Api.failure(GRPC::StatusError.new(GRPC::Status.unimplemented)).should eq("Unsupported")
    MinknowTui::Api.failure(GRPC::StatusError.new(GRPC::StatusCode::UNAUTHENTICATED)).should eq("Authentication required")
    MinknowTui::Api.failure(GRPC::StatusError.new(GRPC::StatusCode::FAILED_PRECONDITION)).should eq("Not applicable / no active run")
  end

  it "cancels registered streams once and immediately cancels late registrations" do
    scope = MinknowTui::Scope.new
    count = 0
    scope.register { count += 1; nil }
    scope.stop
    scope.stop
    scope.register { count += 1; nil }
    count.should eq(2)
  end
end
