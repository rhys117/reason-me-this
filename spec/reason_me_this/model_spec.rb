RSpec.describe ReasonMeThis::Model do
  let(:connection) { FakeConnection.new(200, 'total_paid' => '55830') }
  let(:rep_class) do
    Class.new do
      include ReasonMeThis::Model

      attr_reader :deals

      def initialize(deals) = @deals = deals

      reasons :statement, with: 'sales_commission', version: 3, calculation: :year do
        facts { |year| {deals: deals.select { |deal| deal[:closed].year == year }} }
      end
    end
  end
  let(:deals) { [{id: 'D1', closed: Date.new(2026, 1, 20)}, {id: 'D0', closed: Date.new(2025, 12, 1)}] }
  let(:rep) { rep_class.new(deals) }

  before { ReasonMeThis.configure { |config| config.connection = connection } }
  after { ReasonMeThis.configure { |config| config.connection = nil } }

  it 'runs the definition on facts the block builds from the instance and the arguments' do
    expect(rep.statement(2026).total_paid).to eq(BigDecimal('55830'))
    expect(connection.requests).to eq([[:post, '/definitions/sales_commission/run',
                                        {facts: {deals: [deals.first]}, calculation: :year, version: 3}]])
  end

  it 'remembers each answer by its arguments' do
    rep.statement(2026)
    rep.statement(2026)
    rep.statement(2025)

    expect(connection.requests.map { |request| request.last[:facts][:deals].map { |deal| deal[:id] } }).to eq([['D1'], ['D0']])
  end

  it 'explains the same run with its steps' do
    connection = FakeConnection.new(200, 'outputs' => {'total_paid' => '55830'}, 'steps' => [])
    ReasonMeThis.configure { |config| config.connection = connection }

    expect(rep.statement_explained(2026).outputs.total_paid).to eq(BigDecimal('55830'))
    expect(connection.requests.last.last).to include(trace: true)
  end

  describe 'the version it runs' do
    let(:booking_class) do
      Class.new do
        include ReasonMeThis::Model

        attr_accessor :hired_on, :quoted_with

        reasons(:quote, with: 'hall_hire') { version { quoted_with } }
        reasons(:hire, with: 'hall_hire') { as_of { hired_on } }
        reasons(:year, with: 'hall_hire') { as_of { |year| Date.new(year, 12, 31) } }
      end
    end

    def asked = connection.requests.map { |request| request.last.except(:facts) }

    it 'is the one a record names, for the answer and for what is saved, and the latest when it names none' do
      allow(connection).to receive(:request).and_wrap_original do |request, *sent|
        request.call(*sent)
        [200, {'outputs' => {}, 'steps' => [], 'version' => 3}]
      end
      booking = booking_class.new
      booking.quote!
      booking.quoted_with = 3
      booking.quote!
      booking.quote_explained

      expect(asked).to eq([{trace: true}, {version: 3, trace: true}, {version: 3, trace: true}])
    end

    it 'is the one in force on the day a record names, or today when it names none' do
      booking_class.new.hire
      booking_class.new.tap { |booking| booking.hired_on = Date.new(2026, 6, 30) }.hire
      booking_class.new.year(2026)

      expect(asked).to eq([{}, {on: Date.new(2026, 6, 30)}, {on: Date.new(2026, 12, 31)}])
    end

    it 'is chosen one way' do
      model = Class.new { include ReasonMeThis::Model }

      expect { model.reasons(:quote, with: 'hall_hire', version: 3) { as_of { hired_on } } }.to raise_error(
        ArgumentError, 'hall_hire: give one of version and as_of, not both'
      )
      expect { model.reasons(:quote, with: 'hall_hire', version: 3) { version { 2 } } }.to raise_error(ArgumentError, /version and a version block/)
    end
  end

  it 'runs on the client the instance names, for an app with more than one service' do
    other = FakeConnection.new(200, 'total_paid' => '1')
    rep.define_singleton_method(:reason_me_this_client) { ReasonMeThis::Client.new(connection: other) }

    expect(rep.statement(2026).total_paid).to eq(1)
    expect(connection.requests).to be_empty
  end
end
