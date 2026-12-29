require 'tmpdir'

RSpec.describe ReasonMeThis::Client do
  subject(:client) { described_class.new(connection:) }

  let(:connection) { FakeConnection.new(status, body) }
  let(:status) { 200 }
  let(:body) { {} }

  describe '#run' do
    let(:body) { {'total_paid' => '55830'} }

    it 'posts the facts to the definition and answers its outputs' do
      answer = client.run('sales_commission', {deals: []}, calculation: :year)

      expect(answer.total_paid).to eq(BigDecimal('55830'))
      expect(connection.requests).to eq([[:post, '/definitions/sales_commission/run', {facts: {deals: []}, calculation: :year}]])
    end

    it 'runs the published version asked for' do
      client.run('sales_commission', {}, version: 3)

      expect(connection.requests.last).to eq([:post, '/definitions/sales_commission/run', {facts: {}, version: 3}])
    end

    it 'runs the version in effect on a day' do
      client.run('sales_commission', {}, on: Date.new(2026, 7, 1))

      expect(connection.requests.last.last).to eq(facts: {}, on: Date.new(2026, 7, 1))
    end

    it 'runs the draft, and asks for no version when asked for the latest' do
      client.run('sales_commission', {}, version: 'draft')
      client.run('sales_commission', {}, version: 'latest')

      expect(connection.requests.map(&:last)).to eq([{facts: {}, version: 'draft'}, {facts: {}}])
    end
  end

  describe '#explain' do
    let(:body) { {'outputs' => {'total' => '2.3'}, 'steps' => [{'step' => 'total', 'value' => '2.3'}], 'version' => 3} }

    it 'runs with a trace and answers the outputs with the steps that made them' do
      explained = client.explain('bill', {hours: 2}, calculation: :invoice)

      expect(explained.outputs.total).to eq(BigDecimal('2.3'))
      expect(explained.steps).to eq([{step: 'total', value: BigDecimal('2.3')}])
      expect(connection.requests.last.last).to eq(facts: {hours: 2}, calculation: :invoice, trace: true)
    end

    it 'says which version ran' do
      expect(client.explain('bill', {hours: 2}).version).to eq(3)
    end

    it 'has no events when the service lists none' do
      expect(client.explain('bill', {hours: 2}).events).to eq([])
    end

    context 'when the answer set off events' do
      let(:body) { {'outputs' => {'total' => '120.5'}, 'steps' => [], 'events' => [{'name' => 'over_limit', 'data' => {'over_by' => '20.5'}}]} }

      it 'reads each event by name, with exact values' do
        expect(client.explain('bill', {hours: 2}).events).to eq([ReasonMeThis::Event.new(name: :over_limit, data: {over_by: BigDecimal('20.5')})])
      end
    end
  end

  context 'when it runs the versions in the code' do
    subject(:client) { described_class.new(connection:, blueprints: folder, versions: :code) }

    let(:folder) { Dir.mktmpdir }
    let(:sent) { [{name: 'bill', version: 1, yaml: 'calculations: {}'}] }

    before do
      Dir.mkdir(File.join(folder, 'bill'))
      File.write(File.join(folder, 'bill/v1.yml'), 'calculations: {}')
    end

    after { FileUtils.remove_entry(folder) }

    it 'sends them with the facts, on the day asked for' do
      client.run('bill', {hours: 1}, calculation: :total, on: Date.new(2027, 7, 1))

      expect(connection.requests).
        to eq([[:post, '/try', {blueprints: sent, name: 'bill', facts: {hours: 1}, calculation: :total, on: Date.new(2027, 7, 1)}]])
    end

    it 'reads the files again for each run' do
      client.run('bill', {})
      File.write(File.join(folder, 'bill/v1.yml'), 'edited')
      client.run('bill', {})

      expect(connection.requests.map { |request| request.last[:blueprints].first[:yaml] }).to eq(['calculations: {}', 'edited'])
    end

    it 'runs the version of that number when the code holds it' do
      client.run('bill', {}, version: 1)
      client.schema('bill', version: 1)

      expect(connection.requests).to eq([[:post, '/try', {blueprints: sent, name: 'bill', facts: {}, version: 1}],
                                         [:post, '/try/schema', {blueprints: sent, name: 'bill', version: 1}]])
    end

    it 'runs the published version for a number and a name the code does not hold, and for the draft' do
      client.run('bill', {}, version: 2)
      client.run('bill', {}, version: 'draft')
      client.run('fee', {})

      expect(connection.requests.map { |request| request[1] }).to eq([*(['/definitions/bill/run'] * 2), '/definitions/fee/run'])
    end

    it 'runs the one in the code for the latest' do
      client.run('bill', {}, version: 'latest')

      expect(connection.requests).to eq([[:post, '/try', {blueprints: sent, name: 'bill', facts: {}}]])
    end

    it 'answers their schema' do
      client.schema('bill', calculation: :total)

      expect(connection.requests).to eq([[:post, '/try/schema', {blueprints: sent, name: 'bill', calculation: :total}]])
    end

    context 'with the steps' do
      let(:body) { {'outputs' => {'total' => '6'}, 'steps' => [], 'version' => 1} }

      it 'explains one, giving the number of the version that ran' do
        expect(client.explain('bill', {})).to have_attributes(version: 1, outputs: have_attributes(total: 6))
      end
    end

    context 'with a blueprint to prove' do
      let(:body) { {'problems' => [], 'passed' => 0, 'failed' => 0, 'cases' => []} }

      it 'checks it beside them' do
        client.prove(ReasonMeThis::Blueprint.define { calculation(:fee) { formula :fee, '6' } })

        expect(connection.requests.last).to match([:post, '/check', hash_including(blueprints: sent)])
      end
    end

    context 'when the service refuses a schema' do
      let(:status) { 422 }
      let(:body) { {'problems' => ['there is no calculation total']} }

      it 'raises InvalidRequest' do
        expect { client.schema('bill') }.to raise_error(ReasonMeThis::InvalidRequest)
      end
    end
  end

  it 'refuses a setting for versions it does not know' do
    expect { described_class.new(connection:, versions: :planned) }.to raise_error(ReasonMeThis::Error, 'versions should be :published or :code, not :planned')
  end

  describe '#prove' do
    let(:blueprint) do
      ReasonMeThis::Blueprint.define do
        calculation :bill do
          formula :total, 'units * 3'
          outputs :total
          example 'two units', facts: {units: 2}, expect: {total: 6}
        end
      end
    end
    let(:body) { {'problems' => [], 'passed' => 1, 'failed' => 0, 'cases' => []} }

    it 'checks the blueprint with the examples it gives and answers the report' do
      expect(client.prove(blueprint)).to eq(problems: [], passed: 1, failed: 0, cases: [])
      expect(connection.requests).to eq([[:post, '/check', {yaml: blueprint.yaml, cases: blueprint.cases_yaml}]])
    end

    context 'when an example fails' do
      let(:body) { {'problems' => [], 'passed' => 0, 'failed' => 1, 'cases' => [{'name' => 'two units', 'passed' => false}]} }

      it 'raises Rejected with the report' do
        expect { client.prove(blueprint) }.to raise_error(ReasonMeThis::Rejected, 'the definition was not accepted: 1 cases failed') do |error|
          expect(error.report[:cases]).to eq([{name: 'two units', passed: false}])
        end
      end
    end

    context 'when the blueprint has problems' do
      let(:body) { {'problems' => ['total: step total uses units'], 'passed' => 0, 'failed' => 0, 'cases' => []} }

      it 'raises Rejected with the problems' do
        expect { client.prove(blueprint) }.to raise_error(ReasonMeThis::Rejected, 'the definition was not accepted: total: step total uses units')
      end
    end
  end

  describe '#push' do
    let(:body) { {'problems' => [], 'passed' => 2, 'failed' => 0, 'cases' => []} }

    it 'saves the draft and answers its report' do
      report = client.push('bill', yaml: 'calculations: {}', cases: '[]')

      expect(report).to eq(problems: [], passed: 2, failed: 0, cases: [])
      expect(connection.requests).to eq([[:put, '/definitions/bill', {yaml: 'calculations: {}', cases: '[]'}]])
    end

    it 'sends no cases when none are given' do
      client.push('bill', yaml: 'calculations: {}')

      expect(connection.requests.last.last).to eq(yaml: 'calculations: {}', cases: '')
    end

    context 'when the draft has problems' do
      let(:status) { 422 }
      let(:body) { {'problems' => ['calculations is missing']} }

      it 'raises Rejected with the report' do
        expect { client.push('bill', yaml: '') }.to raise_error(ReasonMeThis::Rejected) do |error|
          expect(error.message).to eq('the definition was not accepted: calculations is missing')
          expect(error.report).to eq(problems: ['calculations is missing'])
        end
      end
    end
  end

  describe '#publish' do
    let(:status) { 201 }
    let(:body) { {'version' => 4, 'effective_from' => '2026-11-08', 'live_version' => 4} }

    it 'publishes the draft and answers its version, the day it takes effect and the live version' do
      expect(client.publish('bill')).to eq(version: 4, effective_from: Date.new(2026, 11, 8), live_version: 4)
      expect(connection.requests).to eq([[:post, '/definitions/bill/publish', nil]])
    end

    it 'asks for a refusal when it would break a definition that imports it, when told to' do
      client.publish('bill', break_dependents: false)

      expect(connection.requests).to eq([[:post, '/definitions/bill/publish', {break_dependents: false}]])
    end

    it 'publishes to take effect on a day, keeping the live version live when asked' do
      client.publish('bill', effective_from: Date.new(2026, 12, 1), live: false)

      expect(connection.requests.last.last).to eq(effective_from: Date.new(2026, 12, 1), live: false)
    end

    context 'when a case fails' do
      let(:status) { 422 }
      let(:body) { {'problems' => [], 'passed' => 1, 'failed' => 2, 'cases' => []} }

      it 'raises Rejected saying how many cases failed' do
        expect { client.publish('bill') }.to raise_error(ReasonMeThis::Rejected, 'the definition was not accepted: 2 cases failed')
      end
    end
  end

  describe '#schema' do
    let(:body) do
      {'calculation' => 'bill', 'version' => 3,
       'inputs' => {'$schema' => 'https://json-schema.org/draft/2020-12/schema', 'properties' => {'plan' => {'enum' => %w[1042 2026-07-01]}}},
       'outputs' => {'properties' => {'total' => {'type' => %w[string number]}}}}
    end

    it 'answers the JSON Schemas as the service sent them, for a JSON Schema validator' do
      expect(client.schema('bill')).to eq(body)
      expect(connection.requests).to eq([[:get, '/definitions/bill/schema', nil]])
    end

    it 'asks for a calculation of a version, or the one in effect on a day' do
      client.schema('bill', version: 3, calculation: :year)
      client.schema('bill', on: Date.new(2026, 7, 1))

      expect(connection.requests.map { |request| request[1] }).to eq(
        ['/definitions/bill/schema?calculation=year&version=3', '/definitions/bill/schema?on=2026-07-01']
      )
    end
  end

  describe '#definitions' do
    let(:body) { {'definitions' => [{'name' => 'bill', 'published_version' => 3, 'updated_at' => '2026-11-04T10:00:00Z'}]} }

    it 'lists the definitions on the service' do
      expect(client.definitions).to eq([{name: 'bill', published_version: 3, updated_at: Time.utc(2026, 11, 4, 10)}])
      expect(connection.requests).to eq([[:get, '/definitions', nil]])
    end
  end

  describe '#definition' do
    let(:body) { {'name' => 'bill', 'yaml' => 'calculations: {}', 'cases' => '[]', 'published_version' => 3} }

    it 'reads one definition with its draft and cases' do
      expect(client.definition('bill')).to eq(name: 'bill', yaml: 'calculations: {}', cases: '[]', published_version: 3)
      expect(connection.requests).to eq([[:get, '/definitions/bill', nil]])
    end
  end

  describe 'when the service refuses' do
    {
      [401, {'error' => 'unauthorized'}] => [ReasonMeThis::Unauthorized, 'the service refused the API key'],
      [404, {'error' => 'no definition named bill'}] => [ReasonMeThis::NotFound, 'no definition named bill'],
      [410, {'error' => 'bill version 2 is retired'}] => [ReasonMeThis::Gone, 'bill version 2 is retired'],
      [422, {'error' => 'divided by zero in rate'}] => [ReasonMeThis::StepFailed, 'divided by zero in rate'],
      [503, {'error' => 'the run took too long'}] => [ReasonMeThis::Timeout, 'the run took too long'],
      [500, {}] => [ReasonMeThis::Error, 'the service answered HTTP 500']
    }.each do |(code, answer), (error, message)|
      context "with HTTP #{code} #{answer}" do
        let(:status) { code }
        let(:body) { answer }

        it "raises #{error.name.split('::').last}" do
          expect { client.run('bill', {}) }.to raise_error(error, message)
        end
      end
    end

    context 'with problems in the facts' do
      let(:status) { 422 }
      let(:body) { {'problems' => ['hours is missing', 'rate must be a number']} }

      it 'raises InvalidFacts naming each problem' do
        expect { client.run('bill', {}) }.to raise_error(ReasonMeThis::InvalidFacts) do |error|
          expect(error.message).to eq('the facts have problems: hours is missing; rate must be a number')
          expect(error.problems).to eq(['hours is missing', 'rate must be a number'])
        end
      end
    end

    {
      'a day that is not a date' => ['on should be a date written YYYY-MM-DD, not "1 July"', -> (client) { client.run('bill', {}, on: '1 July') }],
      'both a version and a day' => ['give version or on, not both', -> (client) { client.run('bill', {}, version: 2, on: Date.new(2026, 7, 1)) }],
      'a schema on a day that is not a date' => ['on should be a date written YYYY-MM-DD, not "soon"', -> (client) { client.schema('bill', on: 'soon') }],
      'a day to publish from that is not a date' => ['effective_from should be a date written YYYY-MM-DD, not "monday"',
                                                     -> (client) { client.publish('bill', effective_from: 'monday') }]
    }.each do |asked, (said, call)|
      context "with #{asked}" do
        let(:status) { 422 }
        let(:body) { {'problems' => [said]} }

        it 'raises InvalidRequest saying what the service said, from the wording when it does not mark refused' do
          expect { call.call(client) }.to raise_error(ReasonMeThis::InvalidRequest) do |error|
            expect(error.message).to eq(said)
            expect(error.problems).to eq([said])
          end
        end
      end
    end

    context 'with a refusal the service marks as the request' do
      let(:status) { 422 }
      let(:body) { {'problems' => ['bill is a shipped blueprint with no versions, so on does not apply'], 'refused' => 'request'} }

      it 'raises InvalidRequest whatever the problem says' do
        expect { client.run('bill', {}, on: Date.new(2026, 7, 1)) }.to raise_error(
          ReasonMeThis::InvalidRequest, 'bill is a shipped blueprint with no versions, so on does not apply'
        )
      end
    end

    context 'with a schema for a calculation the definition does not have' do
      let(:status) { 422 }
      let(:body) { {'problems' => ['no calculation named week']} }

      it 'raises InvalidRequest, not InvalidFacts, as a schema takes no facts' do
        expect { client.schema('bill', calculation: :week) }.to raise_error(ReasonMeThis::InvalidRequest, 'no calculation named week')
      end
    end

    context 'with facts that mention a date' do
      let(:status) { 422 }
      let(:body) { {'problems' => ['fact on should be a date written YYYY-MM-DD, not "soon"']} }

      it 'still raises InvalidFacts' do
        expect { client.run('bill', {on: 'soon'}) }.to raise_error(ReasonMeThis::InvalidFacts)
      end
    end

    it 'keeps every error under ReasonMeThis::Error' do
      errors = %i[Unauthorized NotFound Gone InvalidFacts InvalidRequest StepFailed Timeout Unreachable].map { |name| ReasonMeThis.const_get(name) }

      expect(errors).to all(be < ReasonMeThis::Error)
    end
  end
end
