require 'open3'
require 'tmpdir'
require 'yaml'
require_relative '../fixtures/typed/room_hire'
require_relative '../fixtures/typed/venue_hire'

RSpec.describe ReasonMeThis::Blueprint do
  let(:fixtures) { File.expand_path('../fixtures', __dir__) }

  def read(yaml) = YAML.safe_load(yaml, permitted_classes: [Date])

  it 'builds the document a blueprint file holds' do
    expect(ROOM_HIRE.to_h).to eq(read(File.read(File.join(fixtures, 'blueprints/room_hire/blueprint.yml'))))
    expect(read(ROOM_HIRE.yaml)).to eq(ROOM_HIRE.to_h)
  end

  it 'gives the examples of its calculations as the cases a cases file holds, and leaves them out of the document' do
    expect(ROOM_HIRE.cases).to eq(read(File.read(File.join(fixtures, 'blueprints/room_hire/cases.yml'))))
    expect(read(ROOM_HIRE.cases_yaml)).to eq(ROOM_HIRE.cases)
  end

  it 'names the calculation of an example that is not the first, and writes its facts as a blueprint writes values' do
    blueprint = described_class.define do
      calculation(:hire) { outputs :total }
      calculation :deposit do
        example 'a fifth down', facts: {total: BigDecimal('150.10'), on: Date.new(2026, 7, 1)}, expect: {due: BigDecimal('30.02')}, events: [:paid]
      end
    end

    expect(blueprint.cases_yaml).to eq(<<~YAML)
      - name: a fifth down
        facts:
          total: 150.1
          'on': 2026-07-01
        expect:
          due: 30.02
        events: [paid]
        calculation: deposit
    YAML
    expect(described_class.define { calculation(:hire) { outputs :total } }.cases).to eq([])
  end

  it 'writes the day an example runs on, for a blueprint whose imports change with the day' do
    blueprint = described_class.define do
      calculation(:hire) { example 'before July', on: Date.new(2026, 6, 30), facts: {hours: 1}, expect: {total: 50} }
    end

    expect(blueprint.cases_yaml).to eq(<<~YAML)
      - name: before July
        facts:
          hours: 1
        expect:
          total: 50
        'on': 2026-06-30
    YAML
  end

  it 'writes decimals exactly, dates as dates, times as ISO 8601 text, and a value used twice in full both times' do
    row = {from: Date.new(2026, 7, 1), opens: Time.new(2026, 7, 1, 9, 0, 0, '+10:00'), rate: BigDecimal('0.1000000000000000000001'), on: 'yes'}
    blueprint = described_class.define do
      table :rates, [row, row]
      calculation(:rate) { outputs :rates }
    end

    expect(blueprint.yaml).to eq(<<~YAML)
      tables:
        rates:
        - from: 2026-07-01
          opens: '2026-07-01T09:00:00+10:00'
          rate: 0.1000000000000000000001
          'on': 'yes'
        - from: 2026-07-01
          opens: '2026-07-01T09:00:00+10:00'
          rate: 0.1000000000000000000001
          'on': 'yes'
      calculations:
        rate:
          steps: {}
          outputs: [rates]
    YAML
  end

  it 'writes every kind of step as a blueprint file does, each with what goes beside it' do
    expect(VENUE_HIRE.to_h.dig('calculations', 'booking', 'steps')).to eq(read(<<~YAML))
      pieces:
        slice: {over: sessions, without: breaks, at_hours: [0, 7, 18, 21], after: {minutes: overtime_after, per: DATE(from), tag: overtime}}
      priced: {value: run piece over pieces, position: place}
      minutes: sum minutes of priced
      cost: sum amount of priced
      by_period: group priced by period, sum amount
      discount: decide discount in discounts by members and day, first, default 0
      loyalty:
        pick: highest
        rules:
          club: {when: members >= 50, value: 15}
          group: {when: members >= 20, value: 12}
        otherwise: 0
      "off": highest of discount and loyalty
      total: less(cost, off)
      deposit: {value: 'ROUND(total * 0.2, 2)', when: NOT(deposit_paid), else: 0}
      instalments: {value: repeat instalment, times: 3, with: {total: total}, position: number}
      note: CONCAT("Booked for ", minutes, " minutes")
    YAML
  end

  it 'writes an input as its type and what else is said of it, with quotes where a word needs them' do
    blueprint = described_class.define do
      calculation :hire do
        inputs do
          string :room, one_of: ['the hall', 'bar, upstairs', 'rates.period'], default: 'bar, upstairs'
          string :period, one_of: 'rates.period', optional: true
          number :hourly, one_of: [60, BigDecimal('82.50')], default: 61.5
          date :from, default: Date.new(2026, 7, 1)
          boolean :member, default: false
          list :breaks, default: []
          list(:extras, default: [{item: 'chairs', price: BigDecimal('1.5')}]) { string :item, default: 'chairs' }
          input :guests, 'number, optional'
        end
      end
    end

    expect(blueprint.to_h.dig('calculations', 'hire', 'inputs')).to eq(
      'room' => 'string, one of the hall | "bar, upstairs" | "rates.period", default "bar, upstairs"', 'period' => 'string, one of rates.period, optional',
      'hourly' => 'number, one of 60 | 82.5, default 61.5', 'from' => 'date, default 2026-07-01', 'member' => 'boolean, default false',
      'breaks' => 'list, default none', 'extras' => {'type' => 'list, default [{item: "chairs", price: 1.5}]', 'of' => {'item' => 'string, default chairs'}},
      'guests' => 'number, optional'
    )
  end

  it 'refuses a word no input can have, and a step or an event with the name of another' do
    inputs = -> (&block) { described_class.define { calculation(:hire, &block) } }

    expect { inputs.call { inputs { string :size, default: '5", wide' } } }.to raise_error(ArgumentError, /among its words: it has a double quote/)
    expect { inputs.call { 2.times { step :total, '1' } } }.to raise_error(ArgumentError, 'step total is there twice; give each its own name')
    expect { inputs.call { 2.times { event :late, 'true' } } }.to raise_error(ArgumentError, 'event late is there twice; give each its own name')
  end

  it 'takes the version of an import apart from its name, one import at a time' do
    expect { described_class.define { import 'rates@3' } }.to raise_error(ArgumentError, "write rates@3 as import 'rates', version: 3")
    expect { described_class.define { import 'rates', 'fees', version: 3 } }.to raise_error(ArgumentError, 'import rates, fees one at a time to give a version')
  end

  it 'writes imports, list rows and their defaults, functions, reasons and a repeat that runs until an output is true' do
    blueprint = described_class.define do
      import 'rates', 'shared/tables.yml'
      import 'fees', version: 3
      function 'halved(amount)', 'amount / 2', description: 'Half of it'
      function 'twice(amount)', 'amount * 2'
      calculation :rounds do
        inputs do
          list(:blows) { number :damage, default: 1 }
          string :difficulty, one_of: %w[regular hard]
          number :strength
        end
        requires 'strength > 0', say: 'a fighter has some strength'
        requires 'strength < 100'
        step :fight, 'repeat round', until: :over, limit: 50, carry: {standing: :standing_after}, start: {standing: 10}
        outputs :fight
        event :lost, 'fight.standing = 0'
      end
    end

    expect(blueprint.to_h).to eq(read(<<~YAML))
      imports: [rates, shared/tables.yml, fees@3]
      functions:
        halved(amount): {description: Half of it, value: amount / 2}
        twice(amount): amount * 2
      calculations:
        rounds:
          inputs:
            blows: {type: list, of: {damage: 'number, default 1'}}
            difficulty: string, one of regular | hard
            strength: number
          requires:
            - a fighter has some strength: strength > 0
            - strength < 100
          steps:
            fight: {value: repeat round, until: over, limit: 50, carry: {standing: standing_after}, start: {standing: 10}}
          outputs: [fight]
          events:
            lost: fight.standing = 0
    YAML
  end

  it 'type checks in a strict file, as does a blueprint written with it' do
    checked, status = Open3.capture2e({'SRB_SKIP_GEM_RBIS' => '1'}, 'bundle', 'exec', 'srb', 'tc', chdir: File.expand_path('../..', __dir__))

    expect([checked.strip, status.success?]).to eq(['No errors! Great job.', true])
  end

  it 'is a blueprint the engine finds no problem with, whatever steps it has', :engine do
    Dir.mktmpdir do |blueprints|
      FileUtils.mkdir_p(File.join(blueprints, 'venue_hire'))
      File.write(File.join(blueprints, 'venue_hire/blueprint.yml'), VENUE_HIRE.yaml)
      client = ReasonMeThis::Client.new(engine: :rust, blueprints:)
      sessions = [{from: Time.new(2026, 11, 2, 16, 0, 0, '+11:00'), to: Time.new(2026, 11, 2, 22, 0, 0, '+11:00')}]

      answer = client.run('venue_hire', {sessions:, members: 25})

      expect(answer.to_h).to include(minutes: 360, off: 12, total: BigDecimal('404.8'), deposit: BigDecimal('80.96'))
      expect(answer.instalments).to eq([1, 2, 3].map { |number| {number:, due: BigDecimal('134.93')} })
      expect(client.run('venue_hire', {sessions:}).total).to eq(client.run('hall_hire', {sessions:}).total)
    end
  end

  it 'runs on a local engine as the blueprint file does', :engine do
    Dir.mktmpdir do |folder|
      FileUtils.mkdir_p(File.join(folder, 'room_hire'))
      File.write(File.join(folder, 'room_hire/blueprint.yml'), ROOM_HIRE.yaml)
      written, filed = [folder, File.join(fixtures, 'blueprints')].map { |blueprints| ReasonMeThis::Client.new(engine: :rust, blueprints:) }
      facts = {hours: BigDecimal('2.5'), hourly: 61}
      explained = [written, filed].map { |client| client.explain('room_hire', facts) }

      expect(explained.map { |explanation| [explanation.outputs.to_h, explanation.steps] }.uniq.size).to eq(1)
      expect(written.run('room_hire', {total: 150}, calculation: :deposit).due).to eq(30)
    end
  end
end
