require 'json'
require 'fileutils'
require 'optparse'
require 'reason_me_this'
require 'reason_me_this/blueprint/ruby'
require 'reason_me_this/blueprint/yaml'
require 'reason_me_this/cli/output'

module ReasonMeThis
  class CLI
    HOSTED = 'https://reason-me-this.com/api'.freeze
    KEYS = 'https://reason-me-this.com/app/api_keys'.freeze
    SKILLS = '.claude/skills'.freeze
    PLAIN = /\A(?!\.+\z)[\w.-]+\z/

    USAGE = <<~TEXT.freeze
      Usage: rmt COMMAND [arguments] [options]

      Build and prove a blueprint:
        guide                                   print the guide to building a blueprint
        describe                                list step types with examples and the functions formulas can call
        check BLUEPRINT                         list problems with a blueprint file
        fmt BLUEPRINT... [--check]              write blueprint files the one way they are laid out, or say which are not
        test BLUEPRINT [CASES]                  run each case's facts and compare the expected outputs
        run BLUEPRINT [--facts FILE] [--calculation NAME] [--trace]
                                                run a blueprint file; facts come from FILE or standard input

      Skills for an agent:
        skills                                  list the skills the service offers an agent
        skills install [--dir DIR] [--force]    write them into DIR (.claude/skills by default), replacing
                                                files already there only with --force

      Publish and run definitions:
        push NAME BLUEPRINT [CASES]             save a definition's draft, checked and tested
        publish NAME [--effective-from DATE] [--no-live] [--no-break-dependents]
                                                publish the draft as the next version
        run NAME [--version N|draft|--on DATE] [...]
                                                run a definition, or a shipped blueprint, by name
        schema NAME [--version N|draft|--on DATE] [--calculation NAME]
                                                print JSON Schemas for a calculation's inputs and outputs
        list                                    list the definitions and their published versions

      Keep a blueprint as Ruby:
        ruby BLUEPRINT                          write a YAML blueprint file as the Ruby that builds it, beside it

      Keep blueprints in an app's code, a file for each version: config/blueprints/NAME/v1.yml (or .rb) and
      v2-2027-07-01.yml, with their examples in v1.cases.yml and v2.cases.yml:
        next NAME [--from DATE]                 copy the version in force on DATE (today, in UTC, by default) as the next one
        pull NAME [--ruby]                      write the versions the code does not have
          --draft                               write the draft instead, as the next version
        plan                                    say how they differ from what is published, and publish nothing
        apply [--revision REVISION]             publish what differs, all of them or none
          --overwrite                           go ahead though it undoes what was done on the site
          --no-break-dependents                 refuse when a definition it does not publish would stop passing
      Each takes --in DIR for a folder other than config/blueprints.

      A BLUEPRINT ending in .yml, .yaml or .rb or containing a / is a file; anything else is a name. A .rb file
      is run, and the ReasonMeThis::Blueprint it ends with is sent as YAML, with the examples it gives as its
      cases when no CASES file is named.
      --on YYYY-MM-DD picks the version in effect that day. publish --effective-from makes the new version take
      effect on that day (today by default); --no-live keeps the version that is live now live, so the new one waits.
      publish goes ahead when a definition that imports NAME would stop passing, and says how it fails;
      --no-break-dependents refuses instead.
      Every command but guide, describe and skills needs RMT_API_KEY (create one at #{KEYS}).
      RMT_API_URL defaults to #{HOSTED}.

      Options for any command:
        --json                                  answer in JSON (the default when output is not a terminal)
        --text                                  answer in text (the default at a terminal)

      Exit codes: 0 success, 1 a run failed or the service has no such definition or version (404, 410),
      2 the blueprint has problems, is not laid out, or cannot be applied, 3 a case failed, 64 usage, 69 the service could not be reached,
      77 the service refused the key
    TEXT

    WORKFLOW = <<~MARKDOWN.freeze
      # Building a blueprint

      A blueprint is a YAML file describing calculations as data. You can turn a source document (a rulebook
      chapter, a price list, a policy) into a blueprint, prove it against worked examples, and run it.

      ## Workflow

      1. Run `rmt describe` to see every step type with an example, and the functions formulas can call.
      2. Read the source and list the outputs it asks for and the facts they depend on.
      3. Write worked examples first, in a cases file, from figures in the source where it gives them. Work out
         others by hand and say so in the case name.
      4. Write the blueprint.
      5. Run `rmt check BLUEPRINT` until it prints no problems, then `rmt fmt BLUEPRINT` to write it the way every
         blueprint is laid out.
      6. Run `rmt test BLUEPRINT CASES` until every case passes. Change the blueprint, not the cases,
         unless a case was worked out wrongly.
      7. Run `rmt run BLUEPRINT --facts FACTS.json` for new facts. Add `--trace` to see how every step
         was reached when a value surprises you.
      8. `rmt push NAME BLUEPRINT CASES` saves it as the draft of the definition NAME, and `rmt publish NAME`
         makes the draft the next version, which applications call. A draft with problems or a failing case
         is refused. `--effective-from DATE` makes it take effect on that day, and `--no-live` keeps the live
         version live.
      9. `rmt run NAME --facts FACTS.json` runs the live version; `--version draft` tries the draft first, and
         `--on DATE` runs the version in effect that day. `rmt schema NAME` prints the JSON Schemas of its facts
         and outputs, for a validator.

      An app may keep its blueprints in its own code instead, a file for each version in `config/blueprints/NAME`. There,
      `rmt next NAME` starts the next version for you to edit, `rmt plan` says what it changes and what would stop it, and
      `rmt apply` publishes it. Never edit a version that is published: a change is always a new file.

      Every command prints JSON to standard output when it is not a terminal, which is how an agent runs it,
      and text at a terminal; `--json` or `--text` chooses either way. Exit codes: 0 success, 1 a run failed
      or the service has no such definition or version, 2 the blueprint has problems, 3 a case failed,
      64 usage, 69 the service could not be reached, 77 the service refused the key. A blueprint imports
      others by name (`imports: [rates]`, `rates@2`, `rates@draft`), never by path.

    MARKDOWN

    def self.call(argv, env: ENV, connection: nil, **io)
      key = env['RMT_API_KEY'].to_s
      connection ||= Connection.new(env['RMT_API_URL'].to_s.empty? ? HOSTED : env['RMT_API_URL'], key)
      new(out: io.fetch(:out, $stdout), err: io.fetch(:err, $stderr), input: io.fetch(:input, $stdin), connection:, keyed: !key.empty?).call(argv.dup)
    end

    def initialize(out:, err:, input:, connection:, keyed:)
      @out = out
      @err = err
      @input = input
      @connection = connection
      @keyed = keyed
    end

    def call(argv)
      @output = Output.for(@out, format(argv))
      command = argv.shift
      return help(argv.first) if command == 'help'
      return help(command) if argv.delete('--help')

      dispatch(command, argv)
    rescue OptionParser::ParseError, Errno::ENOENT => e
      @err.puts(e.message)
      usage
    rescue Unreadable, Blueprint::Ruby::Unwritable => e
      answered(:problems, {'problems' => [e.message]}, 2)
    end

    private

    def dispatch(command, argv)
      case command
      when 'guide', 'describe', 'list' then send(command)
      when 'skills', 'plan', 'apply' then send(command, argv)
      when 'check', 'fmt', 'test', 'run', 'schema', 'push', 'publish', 'pull', 'ruby' then argv.any? ? send(command, argv) : usage
      when 'next' then argv.any? ? following(argv) : usage
      else usage
      end
    end

    def format(argv)
      chosen = %w[--json --text].select { |flag| argv.delete(flag) }
      chosen.last&.delete_prefix('--')&.to_sym
    end

    def guide
      on_service(:get, '/describe', keyless: true) do |_status, answer|
        @out.print(WORKFLOW, answer['guide'])
        0
      end
    end

    def describe
      on_service(:get, '/describe', keyless: true) { |_status, answer| answered(:describe, answer.except('guide'), 0) }
    end

    def skills(argv)
      options = {dir: SKILLS, force: false}
      OptionParser.new do |parser|
        parser.on('--dir DIR') { |dir| options[:dir] = dir }
        parser.on('--force') { options[:force] = true }
      end.parse!(argv)
      return usage unless argv.empty? || argv == ['install']

      on_service(:get, '/skills', keyless: true) do |_status, answer|
        next install(answer['skills'], **options) if argv.any?

        answered(:skills, {'skills' => answer['skills'].map { |skill| skill.slice('name', 'description') }}, 0)
      end
    end

    def install(skills, dir:, force:)
      files = skills.flat_map { |skill| skill['files'].map { |path, content| [File.join(skill['name'], path), content] } }.to_h
      unsafe = files.keys.reject { |path| path.split('/').all?(PLAIN) }
      if unsafe.any?
        return answered(:problems, {'problems' => unsafe.map do |path|
          "#{path} is not a path inside its skill's folder, so nothing was written"
        end}, 1)
      end

      write_new(files.transform_keys { |path| File.join(dir, path) }, force:)
    end

    def check(argv)
      on_service(:post, '/check', {yaml: blueprint(argv.first)}) do |_status, answer|
        answered(:problems, answer.slice('problems', 'details', 'warnings', 'imports'), answer['problems'].any? ? 2 : 0)
      end
    end

    def fmt(argv)
      return check_layout(argv - ['--check']) if argv.include?('--check')

      laid_out(argv) do |changed|
        changed.each { |path, written| File.write(path, written) }
        answered(:laid_out, {'laid_out' => changed.keys}, 0)
      end
    end

    def check_layout(paths)
      return usage if paths.empty?

      laid_out(paths) { |changed| answered(:laid_out, {'not_laid_out' => changed.keys}, changed.empty? ? 0 : 2) }
    end

    # Yields what each file that is not laid out would be, once the service has read every one of them.
    def laid_out(paths)
      changed = {}
      paths.each do |path|
        failed = layout(path) { |written| changed[path] = written unless written == File.read(path) }
        return failed if failed
      end
      yield(changed)
    end

    # The exit code when the service cannot lay the file out, or nil.
    def layout(path)
      raise Unreadable.new("#{path} is Ruby; fmt lays out YAML") if path.end_with?('.rb')

      on_service(:post, '/format', {yaml: File.read(path)}) do |status, answer|
        next answered(:refusal, answer, 1) unless status == 200
        next answered(:problems, unread(path, answer), 2) if answer['problems'].any?

        yield(answer['yaml'])
        nil
      end
    end

    def unread(path, answer) = {'problems' => answer['problems'], 'details' => Array(answer['details']).map { |detail| {**detail, 'source' => path} }}

    def test(argv)
      cases = cases(*argv.first(2)) or return usage

      on_service(:post, '/check', {yaml: blueprint(argv[0]), cases:}) { |_status, answer| answered(:report, answer, proven(answer)) }
    end

    def run(argv)
      options = {}
      OptionParser.new do |parser|
        parser.on('--facts FILE') { |file| options[:facts] = file }
        choosing(parser, options)
        parser.on('--trace') { options[:trace] = true }
      end.parse!(argv)
      facts = read_facts(options) or return 1
      body = {facts:, **options.slice(:calculation, :version, :on, :trace)}
      return ran(:post, "/definitions/#{argv.first}/run", body, options) unless path?(argv.first)

      ran(:post, '/try', {yaml: blueprint(argv.first), **body.except(:version, :on)}, options)
    end

    def choosing(parser, options)
      parser.on('--calculation NAME') { |name| options[:calculation] = name }
      parser.on('--version VERSION') { |version| options[:version] = version }
      parser.on('--on DATE') { |day| options[:on] = day }
    end

    def ran(method, path, body, options)
      on_service(method, path, body) do |status, answer|
        if status == 200
          answered(options[:trace] ? :trace : :outputs, answer, 0)
        else
          answered(:refusal, answer, 1)
        end
      end
    end

    def read_facts(options)
      JSON.parse(options[:facts] ? File.read(options[:facts]) : @input.read, decimal_class: BigDecimal)
    rescue JSON::ParserError => e
      answered(:problems, {'problems' => ["The facts are not valid JSON: #{e.message}"]}, 1)
      nil
    end

    def schema(argv)
      options = {}
      OptionParser.new { |parser| choosing(parser, options) }.parse!(argv)
      query = options.empty? ? '' : "?#{URI.encode_www_form(options)}"
      on_service(:get, "/definitions/#{argv.first}/schema#{query}") do |status, answer|
        status == 200 ? print_schema(answer) : answered(:refusal, answer, 1)
      end
    end

    # A JSON Schema is JSON, so it prints as JSON at a terminal too.
    def print_schema(schema)
      @out.puts(JSON.pretty_generate(schema))
      0
    end

    def push(argv)
      name, file, cases = argv
      return usage unless file

      body = {yaml: blueprint(file), cases: cases(file, cases) || ''}
      on_service(:put, "/definitions/#{name}", body) { |_status, answer| answered(:report, answer, proven(answer)) }
    end

    def publish(argv)
      options = {}
      OptionParser.new do |parser|
        parser.on('--effective-from DATE') { |day| options[:effective_from] = day }
        parser.on('--[no-]live') { |live| options[:live] = live }
        parser.on('--[no-]break-dependents') { |broken| options[:break_dependents] = broken }
      end.parse!(argv)
      on_service(:post, "/definitions/#{argv.first}/publish", (options unless options.empty?)) do |status, answer|
        status == 201 ? answered(:published, answer, 0, name: argv.first) : answered(:report, answer, proven(answer))
      end
    end

    def plan(argv)
      on_service(:post, '/releases/plan', release(argv)) do |status, answer|
        next answered(:refusal, answer, 1) unless status == 200

        answered(:plan, answer, answer['blocked'] ? 2 : 0)
      end
    end

    def apply(argv)
      body = release(argv)
      on_service(:post, '/releases', {revision: revision, **body}) do |status, answer|
        next answered(:applied, answer, 0) if status == 201

        answer.key?('changes') ? answered(:plan, answer, 2) : answered(:refusal, answer, 1)
      end
    end

    def release(argv)
      folder = WorkingCopy::FOLDER
      options = {}
      OptionParser.new do |parser|
        parser.on('--in DIR') { |dir| folder = dir }
        parser.on('--revision REVISION') { |revision| options[:revision] = revision }
        parser.on('--overwrite') { options[:overwrite] = true }
        parser.on('--[no-]break-dependents') { |broken| options[:break_dependents] = broken }
      end.parse!(argv)
      {**options, blueprints: WorkingCopy.new(folder).blueprints}
    end

    # The commit checked out, marked when there are edits it does not have.
    def revision
      IO.popen(%w[git describe --always --dirty --exclude *], err: File::NULL, &:read).strip
    rescue Errno::ENOENT
      ''
    end

    def list
      on_service(:get, '/definitions') { |status, answer| status == 200 ? answered(:definitions, answer, 0) : answered(:refusal, answer, 1) }
    end

    def pull(argv)
      folder = WorkingCopy::FOLDER
      draft = ruby = false
      OptionParser.new do |parser|
        parser.on('--in DIR') { |dir| folder = dir }
        parser.on('--ruby') { ruby = true }
        parser.on('--draft') { draft = true }
      end.parse!(argv)
      copy = WorkingCopy.new(folder)
      name = argv.first
      on_service(:get, "/definitions/#{name}/versions") do |status, answer|
        next answered(:refusal, answer, 1) unless status == 200
        next pull_draft(copy, name, answer['versions'], ruby:) if draft

        lacking = answer['versions'].reject { |version| version['retired'] || copy.include?(name, version['number']) }
        write_new(lacking.map { |version| filed(copy, name, version, ruby:) }.reduce({}, :merge))
      end
    end

    def pull_draft(copy, name, published, ruby:)
      on_service(:get, "/definitions/#{name}") do |status, answer|
        next answered(:refusal, answer, 1) unless status == 200

        number = [*copy.of(name).map(&:number), *published.map { |version| version['number'] }].max.to_i + 1
        write_new(filed(copy, name, {'number' => number, 'effective_from' => (today if number > 1), **answer.slice('yaml', 'cases')}, ruby:))
      end
    end

    # The files that hold a version, by path.
    def filed(copy, name, version, ruby:)
      number, day, yaml, cases = version.values_at('number', 'effective_from', 'yaml', 'cases')
      {copy.path(name, number, day, ruby ? '.rb' : '.yml') => ruby ? as_ruby(yaml, name) : yaml,
       **(cases.to_s.empty? ? {} : {copy.cases_path(name, number) => cases})}
    end

    def following(argv)
      folder = WorkingCopy::FOLDER
      from = today
      OptionParser.new do |parser|
        parser.on('--in DIR') { |dir| folder = dir }
        parser.on('--from DATE') { |day| from = Date.iso8601(day).iso8601 }
      end.parse!(argv)
      copy = WorkingCopy.new(folder)
      name = argv.first
      before = copy.in_force(name, from) or raise Unreadable.new("#{folder} has no #{name} to follow; its first version is #{copy.path(name, 1, nil, '.yml')}")

      number = copy.of(name).last.number + 1
      cases = copy.cases_path(name, before.number)
      write_new({copy.path(name, number, from, File.extname(before.path)) => File.read(before.path),
                 **(File.exist?(cases) ? {copy.cases_path(name, number) => File.read(cases)} : {})})
    rescue Date::Error
      raise Unreadable.new('--from should be a date written YYYY-MM-DD')
    end

    # The service's day, which is when a version from today begins to run there.
    def today = Time.now.utc.to_date.iso8601

    def ruby(argv)
      path = argv.first
      name = File.basename(path, '.*')
      name = File.basename(File.dirname(File.expand_path(path))) if name == 'blueprint' || WorkingCopy::VERSION.match?(File.basename(path))
      write_new({"#{path.sub(/\.ya?ml\z/, '')}.rb" => as_ruby(File.read(path), name)})
    end

    def as_ruby(yaml, name)
      Blueprint::Ruby.write(Blueprint::Yaml.read(yaml), name)
    rescue Psych::SyntaxError => e
      raise Unreadable.new("The blueprint is not valid YAML: #{e.message}")
    end

    def blueprint(path) = BlueprintFile.new(path).yaml

    # The cases file, or without one the examples a Ruby file gives.
    def cases(blueprint, path = nil) = path ? File.read(path) : BlueprintFile.new(blueprint).cases

    def write_new(files, force: false)
      existing = force ? [] : files.keys.select { |path| File.exist?(path) }
      return answered(:problems, {'problems' => existing.map { |path| "#{path} already exists" }}, 1) if existing.any?

      files.each do |path, content|
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, content)
      end
      answered(:created, {'created' => files.keys}, 0)
    end

    def on_service(method, path, body = nil, keyless: false)
      return answered(:problems, {'problems' => ["#{path} needs an API key: create one at #{KEYS} and set RMT_API_KEY"]}, 64) unless keyless || @keyed

      status, answer = @connection.request(method, path, body)
      return answered(:refusal, answer, 77) if [401, 403].include?(status)

      yield(status, answer)
    rescue Unreachable => e
      answered(:refusal, {'error' => e.message}, 69)
    end

    def proven(answer)
      return 1 unless answer.key?('problems')
      return 2 if answer['problems'].any?

      answer['failed'].to_i.positive? ? 3 : 0
    end

    def path?(argument) = argument.end_with?('.yml', '.yaml', '.rb') || argument.include?('/')

    def answered(kind, answer, code, context = {})
      @output.show(kind, answer, **context)
      code
    end

    def help(_command)
      @out.puts(USAGE)
      0
    end

    def usage
      @err.puts(USAGE)
      64
    end
  end
end
