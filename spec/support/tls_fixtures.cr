require "file/tempfile"
require "file_utils"
require "spec"

# Generated once per suite, only when a TLS example needs it.
class TestTLSFixtures
  class_getter instance : self do
    fixtures = new
    Spec.after_suite { fixtures.close }
    fixtures
  end

  def initialize
    @openssl = Process.find_executable("openssl") || raise "TLS specs require the openssl command on PATH"
    @directory = File.tempname("minknow-tui-tls", nil)
    Dir.mkdir(@directory, 0o700)
    begin
      generate
    rescue ex
      close
      raise ex
    end
  end

  def path(name : String) : String
    File.join(@directory, name)
  end

  def ca_a : String
    path("ca-a.crt")
  end

  def ca_b : String
    path("ca-b.crt")
  end

  def server_cert : String
    path("localhost.crt")
  end

  def server_key : String
    path("localhost.key")
  end

  def close : Nil
    FileUtils.rm_rf(@directory)
  end

  private def generate : Nil
    # The roots deliberately have the same subject but different keys.
    File.write(path("ca.cnf"), <<-CONF)
      [req]
      distinguished_name = dn
      x509_extensions = ca
      prompt = no
      [dn]
      CN = MinKNOW TUI test CA
      [ca]
      basicConstraints = critical, CA:TRUE
      keyUsage = critical, keyCertSign, cRLSign
      subjectKeyIdentifier = hash
      CONF

    # Omit the authority key identifier to exercise ambiguous issuer lookup.
    File.write(path("server.cnf"), <<-CONF)
      [server]
      basicConstraints = critical, CA:FALSE
      keyUsage = critical, digitalSignature
      extendedKeyUsage = serverAuth
      subjectAltName = DNS:localhost
      CONF

    {"a", "b"}.each do |name|
      openssl "req", "-new", "-x509", "-newkey", "rsa:2048", "-sha256",
        "-nodes", "-days", "1", "-config", "ca.cnf", "-keyout", "ca-#{name}.key", "-out", "ca-#{name}.crt"
    end
    openssl "req", "-new", "-newkey", "rsa:2048", "-sha256",
      "-nodes", "-subj", "/CN=localhost", "-keyout", "localhost.key", "-out", "localhost.csr"
    openssl "x509", "-req", "-sha256", "-in", "localhost.csr", "-CA", "ca-b.crt", "-CAkey", "ca-b.key",
      "-set_serial", "1", "-days", "1", "-extfile", "server.cnf", "-extensions", "server", "-out", "localhost.crt"
  end

  private def openssl(*args : String) : Nil
    output = IO::Memory.new
    result = Process.run(@openssl, args, chdir: @directory, output: output, error: output)
    raise "openssl #{args.first} failed while generating TLS test fixtures: #{output.to_s.strip}" unless result.success?
  end
end
