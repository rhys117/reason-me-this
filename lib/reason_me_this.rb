require 'reason_me_this/version'
require 'reason_me_this/values'
require 'reason_me_this/answer'
require 'reason_me_this/errors'
require 'reason_me_this/explanation'
require 'reason_me_this/webhook'
require 'reason_me_this/connection'
require 'reason_me_this/blueprint'
require 'reason_me_this/blueprint_file'
require 'reason_me_this/working_copy'
require 'reason_me_this/engines'
require 'reason_me_this/configuration'
require 'reason_me_this/saving'
require 'reason_me_this/recipe'
require 'reason_me_this/model'
require 'forwardable'

module ReasonMeThis
  class << self
    extend Forwardable

    def_delegators :default, :run, :explain, :schema, :prove, :push, :publish, :definitions, :definition

    def configure
      yield configuration
      @default = nil
    end

    def configuration = @configuration ||= Configuration.new

    def default = @default ||= Client.new(**configuration.to_h.compact, on_fallback: configuration.fallback)
  end

  class Client
    # What a service that does not yet mark refused: request says of a day, or of a version and a day, it was
    # asked for (Day::Invalid in its API).
    REQUEST_PROBLEM = /\A(?:(?:on|effective_from) should be a date written YYYY-MM-DD, not |give version or on, not both\z)/

    # With engine, blueprints run in this process from the blueprints folder, and nothing is sent to a service.
    def initialize(url: nil, api_key: nil, engine: nil, blueprints: nil, connection: nil, native_loop: nil, on_fallback: nil)
      raise Error.new('give a url or an engine, not both') if url && engine

      @connection = connection || (engine ? Engines.connection(engine, blueprints:, native_loop:, on_fallback:) : Connection.new(url, api_key))
    end

    def run(name, facts, calculation: nil, version: nil, on: nil, trace: false)
      name, version = pinned(name, version)
      answer = request(:post, at(name, :run), {facts:, calculation:, version:, on:, trace: (true if trace)}.compact)
      return Answer.new(answer) unless trace

      Explanation.new(outputs: Answer.new(answer[:outputs]), steps: answer[:steps], version: answer[:version],
                      events: Array(answer[:events]).map { |event| Event.read(event) }, imports: answer.fetch(:imports, {}))
    end

    def explain(name, facts, calculation: nil, version: nil, on: nil) = run(name, facts, calculation:, version:, on:, trace: true)

    # Checks a blueprint written in Ruby and runs the examples it gives, saving nothing.
    def prove(blueprint)
      report = request(:post, '/check', {yaml: blueprint.yaml, cases: blueprint.cases_yaml})
      raise Rejected.new(report) if report[:problems].any? || report[:failed].to_i.positive?

      report
    end

    def push(name, yaml:, cases: '') = request(:put, at(name), {yaml:, cases:}, invalid: Rejected)

    # live: false leaves the version that is live now live, so the new one waits. break_dependents: false
    # refuses when a definition that imports this one would stop passing; otherwise the answer's dependents say how each does.
    def publish(name, effective_from: nil, live: nil, break_dependents: nil)
      body = {effective_from:, live:, break_dependents:}.compact
      request(:post, at(name, :publish), (body unless body.empty?), invalid: Rejected)
    end

    # The JSON Schemas of a calculation's inputs and outputs, with string keys and values as sent, for a validator.
    def schema(name, calculation: nil, version: nil, on: nil)
      name, version = pinned(name, version)
      query = URI.encode_www_form(Values.write({calculation:, version:, on:}.compact))
      request(:get, [at(name, :schema), *(query unless query.empty?)].join('?'), invalid: InvalidRequest, read: false)
    end

    def definitions = request(:get, '/definitions')[:definitions]

    def definition(name) = request(:get, at(name))

    private

    def at(name, *action) = ['/definitions', name, *action].join('/')

    def pinned(name, version)
      name, pin = name.to_s.split('@', 2)
      [name, version || (pin&.match?(/\A\d+\z/) ? Integer(pin) : pin)]
    end

    def request(method, path, body = nil, invalid: InvalidFacts, read: true)
      status, answer = @connection.request(method, path, body)
      return (read ? Values.read(answer) : answer) if status.between?(200, 299)

      raise(refusal(status, Values.read(answer), invalid))
    end

    def refusal(status, answer, invalid)
      case [status, answer]
      in [401, _] then Unauthorized.new('the service refused the API key')
      in [404, {error:}] then NotFound.new(error)
      in [410, {error:}] then Gone.new(error)
      in [422, {problems:}] then refused(answer, invalid).new(answer)
      in [422, {error:}] then StepFailed.new(error)
      in [503, {error:}] then Timeout.new(error)
      else Error.new(["the service answered HTTP #{status}", answer[:error]].compact.join(': '))
      end
    end

    def refused(answer, invalid)
      return InvalidRequest if answer[:refused] == 'request'

      problems = answer[:problems]
      problems.one? && problems.first.match?(REQUEST_PROBLEM) ? InvalidRequest : invalid
    end
  end
end
