require 'reason_me_this/cli'
require 'stringio'
require 'tmpdir'

RSpec.describe ReasonMeThis::CLI do
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }
  let(:answers) { {} }
  let(:connection) { ScriptedConnection.new(answers) }
  let(:blueprint) { "calculations:\n  total:\n    inputs: {units: {type: number}}\n    steps: [{name: total, formula: units * 3}]\n    outputs: [total]\n" }

  def rmt(*argv, input: '', env: {'RMT_API_KEY' => 'k'}) = described_class.call(argv, out:, err:, input: StringIO.new(input), env:, connection:)

  def json = JSON.parse(out.string)

  def failing = [{'name' => 'two units', 'passed' => false, 'differences' => [{'output' => 'total', 'expected' => '6', 'actual' => '5'}]}]

  around { |example| Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } } }

  before do
    File.write('total.yml', blueprint)
    File.write('cases.yml', "- name: two units\n  facts: {units: 2}\n  expect: {total: 6}\n")
  end

  describe 'check' do
    it 'checks the file on the service and exits 0 when it has no problems' do
      answers[[:post, '/check']] = [200, {'problems' => [], 'passed' => 0, 'failed' => 0, 'cases' => []}]

      expect(rmt('check', 'total.yml')).to eq(0)
      expect(connection.requests).to eq([[:post, '/check', {yaml: blueprint}]])
      expect(json).to eq('problems' => [])
    end

    it 'exits 2 and lists the problems when there are some' do
      answers[[:post, '/check']] = [200, {'problems' => ['total: step total uses y'], 'passed' => 0, 'failed' => 0, 'cases' => []}]

      expect(rmt('check', 'total.yml')).to eq(2)
      expect(json['problems']).to eq(['total: step total uses y'])
    end

    it 'says in text which line each problem and likely mistake is on, and in which import' do
      details = [{'problem' => 'total: step total uses y', 'code' => 'unknown_name', 'line' => 4}]
      warnings = [{'problem' => 'table fees is never used', 'code' => 'unused', 'line' => 9, 'source' => 'rates@3'}]
      answers[[:post, '/check']] = [200, {'problems' => ['total: step total uses y'], 'details' => details, 'warnings' => warnings}]

      rmt('check', 'total.yml', '--text')

      expect(out.string).to eq("✗ 1 problem\n  • total: step total uses y (line 4)\n  ! table fees is never used (line 9 of rates@3)\n")
    end
  end

  describe 'fmt' do
    def written = "calculations:\n  total:\n    steps: []\n"

    it 'writes each file as the service lays it out, and names those it changed' do
      answers[[:post, '/format']] = [200, {'problems' => [], 'yaml' => written}]

      expect(rmt('fmt', 'total.yml')).to eq(0)
      expect(connection.requests).to eq([[:post, '/format', {yaml: blueprint}]])
      expect([json, File.read('total.yml')]).to eq([{'laid_out' => ['total.yml']}, written])
    end

    it 'only says which are not laid out with --check, and exits 2' do
      answers[[:post, '/format']] = [200, {'problems' => [], 'yaml' => written}]

      expect(rmt('fmt', 'total.yml', '--check', '--text')).to eq(2)
      expect([out.string, File.read('total.yml')]).to eq(["✗ Not laid out: total.yml\n", blueprint])
    end

    it 'changes nothing when the service cannot read one, and names the file' do
      problem = 'The blueprint is not valid YAML on line 2'
      answers[[:post, '/format']] = [200, {'problems' => [problem], 'details' => [{'problem' => problem, 'line' => 2}]}]

      expect(rmt('fmt', 'total.yml')).to eq(2)
      expect([json['details'], File.read('total.yml')]).to eq([[{'problem' => problem, 'line' => 2, 'source' => 'total.yml'}], blueprint])
    end

    it 'says that a Ruby file is not one it lays out' do
      expect(rmt('fmt', 'total.rb')).to eq(2)
      expect(json).to eq('problems' => ['total.rb is Ruby; fmt lays out YAML'])
    end
  end

  describe 'test' do
    it 'sends the blueprint and its cases and exits 3 when a case fails' do
      answers[[:post, '/check']] = [200, {'problems' => [], 'passed' => 0, 'failed' => 1,
                                          'cases' => failing}]

      expect(rmt('test', 'total.yml', 'cases.yml')).to eq(3)
      expect(connection.requests.first.last).to eq(yaml: blueprint, cases: File.read('cases.yml'))
    end

    it 'says which case failed and how, in text' do
      answers[[:post, '/check']] = [200, {'problems' => [], 'passed' => 1, 'failed' => 1,
                                          'cases' => failing}]

      rmt('test', 'total.yml', 'cases.yml', '--text')

      expect(out.string).to include('1 of 2 cases failed', 'two units', 'total: expected 6, got 5')
    end
  end

  describe 'run' do
    it 'runs a file on the service with facts from standard input' do
      answers[[:post, '/try']] = [200, {'total' => '6'}]

      expect(rmt('run', 'total.yml', input: '{"units": 2}')).to eq(0)
      expect(connection.requests).to eq([[:post, '/try', {yaml: blueprint, facts: {'units' => 2}}]])
      expect(json).to eq('total' => '6')
    end

    it 'runs a definition by name, a version and a calculation with the trace' do
      answers[[:post, '/definitions/bill/run']] = [200, {'outputs' => {'total' => '6'}, 'steps' => []}]
      File.write('facts.json', '{"units": 2.50}')

      expect(rmt('run', 'bill', '--facts', 'facts.json', '--version', 'draft', '--calculation', 'total', '--trace')).to eq(0)
      expect(connection.requests.last.last).to eq(facts: {'units' => BigDecimal('2.50')}, calculation: 'total', version: 'draft', trace: true)
    end

    it 'lists the events a traced run set off, in text' do
      answers[[:post, '/definitions/bill/run']] = [200, {'outputs' => {'total' => '6'}, 'steps' => [{'step' => 'total', 'value' => '6'}],
                                                         'events' => [{'name' => 'large', 'data' => {'total' => '6'}}]}]

      expect(rmt('run', 'bill', '--trace', '--text', input: '{"units": 2}')).to eq(0)
      expect(out.string).to end_with("Sets off\n  large  total 6\n")
    end

    it 'runs the version of a definition in effect on a day' do
      answers[[:post, '/definitions/bill/run']] = [200, {'total' => '6'}]

      expect(rmt('run', 'bill', '--on', '2026-07-01', input: '{}')).to eq(0)
      expect(connection.requests.last.last).to eq(facts: {}, on: '2026-07-01')
    end

    it 'exits 1 with what the service said when given both a version and a day' do
      answers[[:post, '/definitions/bill/run']] = [422, {'problems' => ['give version or on, not both']}]

      expect(rmt('run', 'bill', '--version', '2', '--on', '2026-07-01', input: '{}')).to eq(1)
      expect(json).to eq('problems' => ['give version or on, not both'])
    end

    it 'sends a file with no version or day' do
      answers[[:post, '/try']] = [200, {'total' => '6'}]

      rmt('run', 'total.yml', '--version', '2', '--on', '2026-07-01', input: '{}')

      expect(connection.requests.last.last).to eq(yaml: blueprint, facts: {})
    end

    it 'exits 1 with the problems when the facts do not fit' do
      answers[[:post, '/try']] = [422, {'problems' => ['facts need units']}]

      expect(rmt('run', 'total.yml', input: '{}')).to eq(1)
      expect(json).to eq('problems' => ['facts need units'])
    end
  end

  describe 'schema' do
    def schema = {'calculation' => 'total', 'version' => 3, 'inputs' => {'$schema' => 'https://json-schema.org/draft/2020-12/schema'}, 'outputs' => {}}

    it "prints a definition's JSON Schemas as JSON, even at a terminal" do
      answers[[:get, '/definitions/total/schema']] = [200, schema]

      expect(rmt('schema', 'total', '--text')).to eq(0)
      expect(json).to eq(schema)
    end

    it 'asks for a calculation of a version, or the version in effect on a day' do
      answers[[:get, '/definitions/total/schema?calculation=year&version=draft']] = [200, schema]
      answers[[:get, '/definitions/total/schema?on=2026-07-01']] = [200, schema]

      rmt('schema', 'total', '--calculation', 'year', '--version', 'draft')
      rmt('schema', 'total', '--on', '2026-07-01')

      expect(connection.requests.map { |request| request[1] }).to eq(
        ['/definitions/total/schema?calculation=year&version=draft', '/definitions/total/schema?on=2026-07-01']
      )
    end

    it 'exits 1 when the service has no such definition' do
      answers[[:get, '/definitions/nope/schema']] = [404, {'error' => 'no definition named nope'}]

      expect(rmt('schema', 'nope')).to eq(1)
      expect(json).to eq('error' => 'no definition named nope')
    end
  end

  describe 'push, publish, list and pull' do
    it 'pushes a draft with its cases and exits 3 when the service says a case fails' do
      answers[[:put, '/definitions/total']] =
        [200, {'problems' => [], 'passed' => 0, 'failed' => 1, 'cases' => [{'name' => 'two units', 'passed' => false, 'error' => 'boom'}]}]

      expect(rmt('push', 'total', 'total.yml', 'cases.yml')).to eq(3)
      expect(connection.requests.last.last).to eq(yaml: blueprint, cases: File.read('cases.yml'))
    end

    it 'publishes the draft and says which version it made' do
      answers[[:post, '/definitions/total/publish']] = [201, {'version' => 4}]

      expect(rmt('publish', 'total', '--text')).to eq(0)
      expect(out.string).to include('Published total v4')
    end

    it 'publishes to take effect on a day and leaves the live version live' do
      answers[[:post, '/definitions/total/publish']] = [201, {'version' => 4, 'effective_from' => '2026-12-01', 'live_version' => 3}]

      expect(rmt('publish', 'total', '--effective-from', '2026-12-01', '--no-live', '--text')).to eq(0)
      expect(connection.requests.last.last).to eq(effective_from: '2026-12-01', live: false)
      expect(out.string).to include('Published total v4, in effect from 2026-12-01; v3 is live')
    end

    it 'publishes with no body when given no options' do
      answers[[:post, '/definitions/total/publish']] = [201, {'version' => 4, 'effective_from' => '2026-11-08', 'live_version' => 4}]

      rmt('publish', 'total', '--text')

      expect(connection.requests.last.last).to be_nil
      expect(out.string).to eq("✓ Published total v4\n")
    end

    it 'says what is wrong with each definition that imports it and does not pass with the new version' do
      failure = {'name' => 'two at 3', 'passed' => false, 'differences' => [{'output' => 'total', 'expected' => '6', 'actual' => '10'}]}
      answers[[:post, '/definitions/rates/publish']] = [201, {'version' => 2, 'effective_from' => '2026-12-28', 'live_version' => 2, 'dependents' => [
        {'name' => 'cards', 'version' => 3, 'problems' => [], 'passed' => 1, 'failed' => 0, 'failures' => []},
        {'name' => 'invoice', 'version' => 2, 'problems' => ['step priced runs rate, which is not a calculation'], 'passed' => 0, 'failed' => 0,
         'failures' => []},
        {'name' => 'quote', 'version' => 1, 'problems' => [], 'passed' => 0, 'failed' => 1, 'failures' => [failure]}
      ]}]

      expect(rmt('publish', 'rates', '--text')).to eq(0)
      expect(out.string).to eq(<<~TEXT)
        ✓ Published rates v2

        invoice v2 does not pass with the new version
          • step priced runs rate, which is not a calculation

        quote v1 does not pass with the new version
          ✗ two at 3
              total: expected 6, got 10
      TEXT
    end

    it 'exits 2 when told to refuse and publishing would break a definition that imports it, with the cases that would fail' do
      failure = {'name' => 'two at 3', 'passed' => false, 'differences' => [{'output' => 'total', 'expected' => '6', 'actual' => '10'}]}
      answers[[:post, '/definitions/rates/publish']] = [422, {
        'problems' => ['this would break quote version 1, which imports rates: 1 of its 1 cases would fail'], 'refused' => 'dependents',
        'dependents' => [{'name' => 'quote', 'version' => 1, 'problems' => [], 'passed' => 0, 'failed' => 1, 'failures' => [failure]}]
      }]

      expect(rmt('publish', 'rates', '--no-break-dependents', '--text')).to eq(2)
      expect(connection.requests.last.last).to eq(break_dependents: false)
      expect(out.string).to include('this would break quote version 1', "\nquote v1 does not pass with the new version\n  ✗ two at 3\n")
    end

    it 'exits 2 when the day to publish from is not a date' do
      answers[[:post, '/definitions/total/publish']] = [422, {'problems' => ['effective_from should be a date written YYYY-MM-DD, not "monday"']}]

      expect(rmt('publish', 'total', '--effective-from', 'monday')).to eq(2)
    end

    it 'lists the definitions' do
      answers[[:get, '/definitions']] = [200, {'definitions' => [{'name' => 'total', 'published_version' => 4, 'updated_at' => '2026-11-05T10:00:00Z'}]}]

      expect(rmt('list', '--text')).to eq(0)
      expect(out.string).to include('total', 'v4', '2026-11-05')
    end

    it 'pulls a definition into files and will not overwrite them' do
      answers[[:get, '/definitions/total']] = [200, {'yaml' => blueprint, 'cases' => ''}]

      expect(rmt('pull', 'total', '--dir', 'pulled')).to eq(0)
      expect(File.read('pulled/total/blueprint.yml')).to eq(blueprint)
      expect(rmt('pull', 'total', '--dir', 'pulled')).to eq(1)
    end
  end

  describe 'blueprints in Ruby' do
    def ruby
      <<~RUBY
        # typed: strict

        TOTAL = ReasonMeThis::Blueprint.define do
          calculation :total do
            inputs do
              number :units
            end

            formula :total, 'units * 3'

            outputs :total
          end
        end #: ReasonMeThis::Blueprint
      RUBY
    end

    def sent = ReasonMeThis::Blueprint::Yaml.read(connection.requests.last.last[:yaml])

    it 'writes a blueprint file as Ruby beside it, and will not overwrite it' do
      expect(rmt('ruby', 'total.yml')).to eq(0)
      expect(File.read('total.rb')).to eq(ruby)
      expect(json).to eq('created' => ['total.rb'])
      expect(rmt('ruby', 'total.yml')).to eq(1)
    end

    it 'pulls a definition as Ruby' do
      answers[[:get, '/definitions/total']] = [200, {'yaml' => blueprint, 'cases' => ''}]

      expect(rmt('pull', 'total', '--ruby')).to eq(0)
      expect(File.read('total/blueprint.rb')).to eq(ruby)
      expect(File.exist?('total/blueprint.yml')).to be(false)
    end

    it 'checks, tests, runs and pushes a Ruby file as the YAML it builds' do
      File.write('total.rb', ruby)
      answers[[:post, '/check']] = [200, {'problems' => [], 'passed' => 1, 'failed' => 0, 'cases' => []}]
      answers[[:post, '/try']] = [200, {'total' => 6}]
      answers[[:put, '/definitions/total']] = [200, {'problems' => [], 'passed' => 1, 'failed' => 0, 'cases' => []}]

      codes = [rmt('check', 'total.rb'), rmt('test', 'total.rb', 'cases.yml'), rmt('run', 'total.rb', input: '{"units": 2}'),
               rmt('push', 'total', 'total.rb', 'cases.yml')]

      expect(codes).to eq([0, 0, 0, 0])
      expect(connection.requests.map { |_method, path, _body| path }).to eq(['/check', '/check', '/try', '/definitions/total'])
      expect(connection.requests.map { |*, body| ReasonMeThis::Blueprint::Yaml.read(body[:yaml]) }.uniq).to eq([sent])
      expect(sent).to eq(ReasonMeThis::Blueprint::Yaml.read(blueprint))
    end

    it 'tests and pushes a Ruby file with the examples it gives, unless a cases file is named' do
      File.write('total.rb', ruby.sub("    outputs :total\n", "    outputs :total\n    example 'three units', facts: {units: 3}, expect: {total: 9}\n"))
      answers[[:post, '/check']] = answers[[:put, '/definitions/total']] = [200, {'problems' => [], 'passed' => 1, 'failed' => 0, 'cases' => []}]
      examples = "- name: three units\n  facts:\n    units: 3\n  expect:\n    total: 9\n"

      codes = [rmt('test', 'total.rb'), rmt('push', 'total', 'total.rb'), rmt('test', 'total.rb', 'cases.yml')]

      expect(codes).to eq([0, 0, 0])
      expect(connection.requests.map { |*, body| body[:cases] }).to eq([examples, examples, File.read('cases.yml')])
      expect(sent).to eq(ReasonMeThis::Blueprint::Yaml.read(blueprint))
    end

    it 'exits 64 when a YAML file is tested with no cases file' do
      expect(rmt('test', 'total.yml')).to eq(64)
      expect(connection.requests).to eq([])
    end

    it 'exits 2 with the problem when a Ruby file does not run, does not end with a blueprint, or a file cannot be written as Ruby' do
      File.write('broken.rb', "ReasonMeThis::Blueprint.define do\n  calculation(:total) do\n    sum :total, of: :rows\n  end\nend\n")
      File.write('other.rb', '1 + 1')
      File.write('odd.yml', "version: 2\ncalculations: {}\n")
      File.write('bad.yml', 'calculations: {')

      expect(%w[broken.rb other.rb].map { |file| rmt('check', file) } + %w[odd.yml bad.yml].map { |file| rmt('ruby', file) }).to eq([2, 2, 2, 2])
      expect(out.string).to include('broken.rb could not be run: ArgumentError: wrong number of arguments (given 1, expected 2; required keyword: of) (line 3)',
                                    'other.rb should end with the blueprint it builds, a ReasonMeThis::Blueprint, not 2',
                                    'a blueprint has version, which cannot be written in Ruby', 'The blueprint is not valid YAML')
      expect(connection.requests).to eq([])
    end
  end

  describe 'describe and guide' do
    def catalogue
      {'steps' => {'formula' => {'purpose' => 'work out a value', 'example' => '- name: x'}}, 'input_types' => {}, 'input_options' => {},
       'cases' => {}, 'formulas' => {'functions' => %w[ROUND IF],
                                     'usage' => {'ROUND' => 'ROUND(x, places): rounds half away from zero', 'IF' => 'IF(condition, then, else)'}},
       'guide' => "## Shape\n"}
    end

    before { answers[[:get, '/describe']] = [200, catalogue] }

    it 'lists the step types and functions, without a key' do
      expect(rmt('describe', '--text', env: {})).to eq(0)
      expect(out.string).to include('formula', 'ROUND(x, places): rounds half away from zero', 'IF(condition, then, else)', 'rmt guide')
    end

    it 'prints the workflow for rmt and then the service guide to writing a blueprint, without a key' do
      expect(rmt('guide', env: {})).to eq(0)
      expect(out.string).to include('Run `rmt check BLUEPRINT`', '## Shape')
      expect(out.string).not_to include('reckoning')
    end
  end

  describe 'skills' do
    def skill
      {'name' => 'app-page', 'description' => 'Build a page for an app',
       'files' => {'SKILL.md' => "---\nname: app-page\n---\n", 'assets/template.html' => '<html></html>'}}
    end

    before { answers[[:get, '/skills']] = [200, {'skills' => [skill]}] }

    it 'lists the skills the service offers, without a key' do
      expect(rmt('skills', '--text', env: {})).to eq(0)
      expect(out.string).to include('app-page', 'Build a page for an app')
    end

    it 'lists only their names and descriptions in JSON, not their files' do
      expect(rmt('skills', '--json', env: {})).to eq(0)
      expect(json).to eq('skills' => [{'name' => 'app-page', 'description' => 'Build a page for an app'}])
    end

    it 'installs every skill into .claude/skills, without a key' do
      expect(rmt('skills', 'install', env: {})).to eq(0)
      expect(File.read('.claude/skills/app-page/SKILL.md')).to eq("---\nname: app-page\n---\n")
      expect(File.read('.claude/skills/app-page/assets/template.html')).to eq('<html></html>')
      expect(json['created']).to include('.claude/skills/app-page/SKILL.md')
    end

    it 'installs into another folder, and replaces what is there only when forced' do
      expect(rmt('skills', 'install', '--dir', 'agent/skills', env: {})).to eq(0)
      File.write('agent/skills/app-page/SKILL.md', 'changed here')

      expect(rmt('skills', 'install', '--dir', 'agent/skills', env: {})).to eq(1)
      expect(File.read('agent/skills/app-page/SKILL.md')).to eq('changed here')
      expect(rmt('skills', 'install', '--dir', 'agent/skills', '--force', env: {})).to eq(0)
      expect(File.read('agent/skills/app-page/SKILL.md')).to eq("---\nname: app-page\n---\n")
    end

    it 'writes nothing when a skill names a path outside its own folder' do
      answers[[:get, '/skills']] = [200, {'skills' => [skill.merge('files' => {'../../escape.md' => 'x', 'SKILL.md' => 'y'})]}]

      expect(rmt('skills', 'install', env: {})).to eq(1)
      expect(json['problems'].first).to include('../../escape.md')
      expect(Dir.exist?('.claude')).to be(false)
    end

    it 'writes nothing when a skill has a name that is not a plain folder name' do
      answers[[:get, '/skills']] = [200, {'skills' => [skill.merge('name' => '../up')]}]

      expect(rmt('skills', 'install', env: {})).to eq(1)
      expect(Dir.exist?('.claude')).to be(false)
    end
  end

  describe 'exit codes' do
    it 'exits 64 and says where to get a key when a command needs one and none is set' do
      expect(rmt('check', 'total.yml', env: {})).to eq(64)
      expect(json['problems'].first).to include('RMT_API_KEY', 'https://reason-me-this.com/app/api_keys')
      expect(connection.requests).to be_empty
    end

    it 'exits 77 when the service refuses the key' do
      answers[[:get, '/definitions']] = [401, {'error' => 'unauthorized'}]

      expect(rmt('list')).to eq(77)
    end

    it 'exits 69 when the service cannot be reached' do
      unreachable = Object.new
      def unreachable.request(*) = raise(ReasonMeThis::Unreachable.new('could not reach the service'))

      expect(described_class.call(['list'], out:, err:, input: StringIO.new, env: {'RMT_API_KEY' => 'k'}, connection: unreachable)).to eq(69)
    end

    it 'exits 64 with the usage for an unknown command' do
      expect(rmt('frobnicate')).to eq(64)
      expect(err.string).to include('Usage: rmt COMMAND')
    end
  end
end
