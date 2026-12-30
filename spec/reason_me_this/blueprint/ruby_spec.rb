require 'reason_me_this/blueprint/ruby'
require 'reason_me_this/blueprint/yaml'
require_relative '../../fixtures/typed/venue_hire'

RSpec.describe ReasonMeThis::Blueprint::Ruby do
  def read(yaml) = ReasonMeThis::Blueprint::Yaml.read(yaml)

  def built(ruby) = Module.new.module_eval(ruby)

  it 'writes a blueprint file as the Ruby that builds the same document' do
    yaml = File.read(File.expand_path('../../fixtures/blueprints/room_hire/blueprint.yml', __dir__))

    ruby = described_class.write(read(yaml), 'room_hire')

    expect(ruby).to eq(<<~RUBY)
      # typed: strict

      ROOM_HIRE = ReasonMeThis::Blueprint.define do
        calculation :hire do
          inputs do
            number :hours
            number :hourly, default: 60
            date :booked_on, optional: true
          end

          step :cost, 'hours * hourly'
          step :total, 'ROUND(cost, 2)'

          outputs :total
          output :booked_on, :date, optional: true
          event :long_hire, 'hours > 8', data: [:total]
        end

        calculation :deposit do
          inputs do
            number :total
          end

          step :due, 'ROUND(total / total * total * 0.2, 2)'

          outputs :due
        end
      end #: ReasonMeThis::Blueprint
    RUBY
    expect(built(ruby).to_h).to eq(read(yaml))
  end

  it 'writes every kind of step with its own method, and builds the same document from it' do
    ruby = described_class.write(VENUE_HIRE.to_h, 'venue_hire')

    expect(ruby).to include("rules :loyalty, pick: :highest, otherwise: 0 do\n      rule :club, 'members >= 50', value: 15",
                            "step :deposit, 'ROUND(total * 0.2, 2)', when: 'NOT(deposit_paid)', else: 0",
                            "step :period, 'lookup period in periods, lowest until > hour'",
                            "step :instalments, 'repeat instalment', with: {total: 'total'}, position: :number, times: 3",
                            "slice :pieces, over: :sessions, without: 'breaks', at_hours: [0, 7, 18, 21]",
                            "number :overtime_loading, default: BigDecimal('1.5')", "string :usual_period, one_of: 'rates.period', default: 'daytime'",
                            "{members: '>= 10', day: ['sat', 'sun'], discount: 5},")
    expect(ruby).not_to match(/^\s+input /)
    expect(built(ruby).to_h).to eq(VENUE_HIRE.to_h)
  end

  it 'writes what no method says as the text or the mapping the file has, and still builds the same document' do
    document = read(<<~YAML)
      imports: [rates, fees, tariff@3, levy@draft]
      tables:
        rates:
          - {from: 2026-07-01, 'per hour': 61.5, on: yes, note: "it's late"}
      calculations:
        hire:
          inputs:
            fee: money, optional
            day: date, one of 2026-07-01 | 2026-07-02
            start: date, default 2026-07-01
            size: string, one of "small, low" | large
            breaks: list, default none
            extras: {type: 'list, default [{item: "chair"}]', of: {item: string}}
          steps:
            banded: {band: {by: hours, of: rates}, when: day}
            tier: {pick: first, rules: {low: {when: hours < 2, value: 1, note: short}}}
            switched: on
            total: {value: hours * 61.5, when: hours > 0}
          outputs: [total]
          events: {long: total > 8}
    YAML

    ruby = described_class.write(document, '3 rooms')

    expect(ruby).to include('BLUEPRINT_3_ROOMS = ', "import 'rates', 'fees'\n  import 'tariff', version: 3\n  import 'levy', version: 'draft'\n",
                            %({from: Date.new(2026, 7, 1), "per hour": BigDecimal('61.5'), on: true, note: "it's late"},),
                            "input :fee, 'money, optional'", "input :day, 'date, one of 2026-07-01 | 2026-07-02'",
                            'date :start, default: Date.new(2026, 7, 1)', "string :size, one_of: ['small, low', 'large']", 'list :breaks, default: []',
                            "list :extras, default: [{item: 'chair'}] do",
                            "step :banded, {band: {by: 'hours', of: 'rates'}, when: 'day'}", "step :switched, 'on'",
                            "step :tier, {pick: 'first', rules: {low: {when: 'hours < 2', value: 1, note: 'short'}}}",
                            "step :total, 'hours * 61.5', when: 'hours > 0'", "event :long, 'total > 8'")
    expect(built(ruby).to_h).to eq(document)
  end

  it 'writes contracts, functions, tables that are grids and descriptions, and builds the same document' do
    document = read(<<~YAML)
      description: What a hire costs.
      tables:
        rates:
          columns: [period, hourly, note]
          rows:
            - [day, 60, ~]
            - [late, 99.5, after ten]
      functions:
        between(low, high, share): {description: Part of the way, value: low + share * (high - low)}
        halved(amount): amount / 2
      calculations:
        hire:
          description: One hire.
          inputs: {share: number}
          requires:
            - a share is at most 1: share <= 1
            - share >= 0
          steps: {cost: 'between(60, 99.5, share)'}
          outputs: [cost]
          ensures: [cost > 0]
    YAML

    ruby = described_class.write(document, 'hire')

    expect(ruby).to include("description 'What a hire costs.'",
                            'table :rates, columns: [:period, :hourly, :note], rows: [',
                            "['day', 60, nil],\n    ['late', BigDecimal('99.5'), 'after ten'],\n  ]",
                            "function 'between(low, high, share)', 'low + share * (high - low)', description: 'Part of the way'",
                            "function 'halved(amount)', 'amount / 2'",
                            "requires 'share <= 1', say: 'a share is at most 1'\n    requires 'share >= 0'", "ensures 'cost > 0'")
    expect(built(ruby).to_h).to eq(document)
    expect(read(built(ruby).yaml)).to eq(document)
  end

  it 'says what cannot be written in Ruby' do
    refused = {'calculations: {hire: {steps: {}, events: {late: {data: [total]}}}}' => 'event late needs when, the condition that sets it off',
               'calculations: {hire: {steps: {}, outputs: [{due: date, note: late}]}}' => 'output due has note, which cannot be written in Ruby',
               'calculations: {hire: {steps: {}, outputs: [{due: "date, default 1"}]}}' => 'output due should be its type, and optional if it may be blank',
               'calculations: {hire: {steps: [{name: total, formula: 1}]}}' => 'steps of hire should be a mapping',
               "version: 2\ncalculations: {}" => 'a blueprint has version, which cannot be written in Ruby'}

    refused.each { |yaml, said| expect { described_class.write(read(yaml), 'hire') }.to raise_error(described_class::Unwritable, include(said)) }
  end
end
