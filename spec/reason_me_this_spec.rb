require 'tmpdir'

RSpec.describe ReasonMeThis do
  let(:connection) { FakeConnection.new(200, 'total' => '2.3') }

  after { described_class.configure { |config| config.connection = nil } }

  it 'runs on the default client, built from the configuration' do
    described_class.configure { |config| config.connection = connection }

    expect(described_class.run('bill', {hours: 1}, version: 2).total).to eq(BigDecimal('2.3'))
    expect(connection.requests).to eq([[:post, '/definitions/bill/run', {facts: {hours: 1}, version: 2}]])
  end

  it 'runs the versions it is configured to' do
    described_class.configure do |config|
      config.connection = connection
      config.versions = 'code'
      config.blueprints = Dir.mktmpdir
    end
    FileUtils.mkdir_p(File.join(described_class.configuration.blueprints, 'room_hire'))
    File.write(File.join(described_class.configuration.blueprints, 'room_hire/v1.yml'), 'calculations: {}')

    described_class.run('room_hire', {hours: 1})

    expect(connection.requests.last.take(2)).to eq([:post, '/try'])
  ensure
    FileUtils.remove_entry(described_class.configuration.blueprints)
    described_class.configure do |config|
      config.versions = nil
      config.blueprints = nil
    end
  end

  it 'connects to the configured URL with the configured key' do
    port = closed_port
    described_class.configure do |config|
      config.url = "http://127.0.0.1:#{port}/api"
      config.api_key = 'secret'
    end

    expect { described_class.definitions }.to raise_error(described_class::Unreachable, %r{at http://127\.0\.0\.1:#{port}/api})
  end

  context 'when configured with an engine', :engine do
    after do
      described_class.configure do |config|
        config.engine = nil
        config.blueprints = nil
      end
    end

    it 'runs blueprints from the configured folder, in this process' do
      described_class.configure do |config|
        config.url = nil
        config.engine = :rust
        config.blueprints = File.expand_path('fixtures/blueprints', __dir__)
      end

      expect(described_class.run('room_hire', {hours: 2}).total).to eq(120)
    end
  end

  it 'builds a client of its own for a URL and key, for an app with more than one service' do
    port = closed_port

    expect { ReasonMeThis::Client.new(url: "http://127.0.0.1:#{port}/api", api_key: 'k').publish('bill') }.
      to raise_error(described_class::Unreachable, /#{port}/)
  end
end
