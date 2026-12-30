require 'bigdecimal'
require 'date'
require 'time'
require 'reason_me_this/blueprint/declared'
require 'reason_me_this/blueprint/yaml'

module ReasonMeThis
  class Blueprint
    # Writes a blueprint's document as the Ruby that builds it, so that a blueprint kept as YAML can be kept as Ruby.
    # An input or a step the methods for its kind cannot say is written with input or step, which take what the YAML has.
    class Ruby
      class Unwritable < Error
      end

      WORD = /\A[a-z_][a-z0-9_]*\z/i
      NAME = -> (held) { held.is_a?(String) }
      NAMES = -> (held) { held.is_a?(Hash) && held.values.all?(String) }
      NAME_LIST = -> (held) { held.is_a?(Array) && held.all?(String) }
      FORMULA = -> (held) { held.is_a?(String) || held.is_a?(Numeric) || [true, false].include?(held) }
      CONDITION = -> (held) { held.is_a?(String) || [true, false].include?(held) }
      FORMULAS = -> (held) { held.is_a?(Hash) && held.values.all?(&FORMULA) }
      TEXT = -> (held) { held.is_a?(String) }
      COUNT = -> (held) { held.is_a?(Integer) }
      ANYTHING = -> (held) { !held.nil? }
      SYMBOLS = [NAME, NAMES, NAME_LIST].freeze

      LITERALS = {BigDecimal => -> (held) { "BigDecimal('#{held.to_s('F')}')" },
                  Time => -> (held) { "Time.iso8601('#{held.iso8601}')" },
                  Date => -> (held) { "Date.new(#{held.year}, #{held.month}, #{held.day})" }}.freeze

      # What each method takes as keywords, and what each must hold to be written that way.
      CONDITIONS = {when: TEXT, else: FORMULA}.freeze
      BESIDE = {with: FORMULAS, position: NAME, carry: NAMES, start: FORMULAS, earlier: NAME,
                times: -> (held) { TEXT.call(held) || COUNT.call(held) }, until: NAME, limit: COUNT, **CONDITIONS}.freeze
      SLICE = {from: TEXT, to: TEXT, over: NAME, without: ANYTHING,
               at_hours: -> (held) { TEXT.call(held) || (held.is_a?(Array) && held.all?(Integer)) }, at_times: TEXT, within: ANYTHING, after: ANYTHING}.freeze
      CHOICE = {pick: NAME, otherwise: FORMULA, **CONDITIONS}.freeze
      RULE = {when: CONDITION, value: FORMULA}.freeze
      INPUT = [:default, :optional].freeze
      TYPES = {number: [*INPUT, :one_of], string: [*INPUT, :one_of], date: INPUT, time: INPUT, boolean: INPUT, list: INPUT}.freeze

      def self.write(document, name) = new(document).write(name)

      def initialize(document)
        @document = document
      end

      def write(name)
        unknown(@document, %w[description imports tables functions calculations], 'a blueprint')
        parts = [description(@document), imports, *tables, *functions, *calculations].compact
        constant = name.to_s.upcase.gsub(/[^A-Z0-9]+/, '_').sub(/\A(?=\d|\z)/, 'BLUEPRINT_')
        "# typed: strict\n\n#{constant} = ReasonMeThis::Blueprint.define do\n#{indent(parts.join("\n\n"))}\nend #: ReasonMeThis::Blueprint\n"
      end

      private

      def imports
        together = (@document['imports'] || []).chunk_while { |name, following| [name, following].none? { |import| import.include?('@') } }
        together.map { |names| importing(names) }.join("\n") if together.any?
      end

      def importing(names)
        name, version = names.first.split('@', 2)
        return "import #{names.map { |plain| literal(plain) }.join(', ')}" unless version

        "import #{literal(name)}, version: #{version.match?(/\A\d+\z/) ? version : literal(version)}"
      end

      def tables
        @document.fetch('tables', {}).map do |name, table|
          next "table #{symbol(name)}, #{rows(table)}" if table.is_a?(Array)

          unknown(table, %w[columns rows], "table #{name}")
          "table #{symbol(name)}, columns: #{symbols(table['columns'])}, rows: #{rows(table['rows'])}"
        end
      end

      def rows(rows) = "[\n#{indent(rows.map { |row| "#{literal(row)}," }.join("\n"))}\n]"

      def functions
        @document.fetch('functions', {}).map do |signature, function|
          function = {'value' => function} unless function.is_a?(Hash)
          unknown(function, %w[description value], "function #{signature}")
          described = function.slice('description').transform_values { |text| literal(text) }
          "function #{arguments([literal(signature), literal(function['value'].to_s)], described)}"
        end
      end

      def description(held) = ("description #{literal(held['description'])}" if held['description'])

      def calculations = @document.fetch('calculations', {}).map { |name, calculation| calculation(name, calculation) }

      def calculation(name, calculation)
        unknown(calculation, %w[description inputs requires steps outputs ensures events], "calculation #{name}")
        inputs = calculation['inputs'] || {}
        parts = [
          description(calculation),
          ("inputs do\n#{indent(fields(inputs))}\nend" if inputs.any?),
          contracts(calculation, 'requires'),
          mapping(calculation, 'steps', name).map { |step, held| step(step, held) }.join("\n"),
          [*outputs(calculation['outputs'] || []), *mapping(calculation, 'events', name).map { |event, held| event(event, held) }].join("\n"),
          contracts(calculation, 'ensures')
        ]
        "calculation #{symbol(name)} do\n#{indent(parts.compact.reject(&:empty?).join("\n\n"))}\nend"
      end

      def mapping(calculation, part, name)
        held = calculation.fetch(part, {})
        held.is_a?(Hash) ? held : raise(Unwritable.new("#{part} of #{name} should be a mapping of each name to what it is"))
      end

      def contracts(calculation, kind)
        calculation.fetch(kind, []).map do |contract|
          said, condition = contract.is_a?(Hash) ? contract.first : [nil, contract]
          "#{kind} #{arguments([literal(condition.to_s)], said ? {say: literal(said)} : {})}"
        end.join("\n")
      end

      def fields(fields) = fields.map { |name, field| field(name, field) }.join("\n")

      def field(name, field)
        field = {'type' => field} unless field.is_a?(Hash)
        unknown(field, %w[type of], "input #{name}")
        type, keys = Declared.read(field['type'])
        typed = type && (keys.keys - TYPES.fetch(type, [])).empty? && TYPES.key?(type)
        return "input #{symbol(name)}, #{literal(field['type'])}" unless typed

        call = "#{type} #{arguments([symbol(name)], keys.transform_values { |held| literal(held) })}"
        field['of'] ? "#{call} do\n#{indent(fields(field['of']))}\nend" : call
      end

      def step(name, held)
        return "step #{symbol(name)}, #{literal(held)}" unless held.is_a?(Hash)

        parts = held.transform_keys(&:to_sym)
        rules(name, parts) || slice(name, parts) || passing(name, parts) || "step #{symbol(name)}, #{literal(held)}"
      end

      def passing(name, parts)
        value = parts[:value]
        beside = parts.except(:value)
        "step #{arguments([symbol(name), literal(value)], keywords(BESIDE, beside))}" if FORMULA.call(value) && fits?(BESIDE, beside)
      end

      def slice(name, parts)
        slice = parts[:slice]
        conditions = parts.except(:slice)
        return unless slice.is_a?(Hash) && fits?(CONDITIONS, conditions)

        slice = slice.transform_keys(&:to_sym)
        "slice #{arguments([symbol(name)], {**keywords(SLICE, slice), **keywords(CONDITIONS, conditions)})}" if fits?(SLICE, slice)
      end

      def rules(name, parts)
        choice = parts.except(:rules)
        rules = choices(parts[:rules]) if choice.key?(:pick) && fits?(CHOICE, choice)
        "rules #{arguments([symbol(name)], keywords(CHOICE, choice))} do\n#{indent(rules.join("\n"))}\nend" if rules
      end

      def choices(rules)
        written = rules.map { |name, rule| choice(name, rule.is_a?(Hash) ? rule.transform_keys(&:to_sym) : {when: rule}) } if rules.is_a?(Hash)
        written if written&.all?
      end

      def choice(name, rule)
        "rule #{arguments([symbol(name), literal(rule[:when])], keywords(RULE, rule.except(:when)))}" if rule.key?(:when) && fits?(RULE, rule)
      end

      def fits?(shape, held) = held.all? { |key, value| shape.key?(key) && shape[key].call(value) }

      def keywords(shape, held) = held.to_h { |key, value| [key, SYMBOLS.include?(shape[key]) ? symbols(value) : literal(value)] }

      def outputs(outputs)
        outputs.chunk_while { |earlier, later| earlier.is_a?(String) && later.is_a?(String) }.flat_map do |run|
          run.first.is_a?(String) ? ["outputs #{run.map { |name| symbol(name) }.join(', ')}"] : run.map { |output| output(output) }
        end
      end

      def output(output)
        name, written = output.first
        unknown(output, [name], "output #{name}")
        type, keys = Declared.read(written)
        raise Unwritable.new("output #{name} should be its type, and optional if it may be blank") unless type && (keys.keys - [:optional]).empty?

        "output #{arguments([symbol(name), symbol(type)], keys)}"
      end

      def event(name, event)
        event = {'when' => event} unless event.is_a?(Hash)
        unknown(event, %w[when data], "event #{name}")
        raise Unwritable.new("event #{name} needs when, the condition that sets it off") unless event['when'].is_a?(String)

        "event #{arguments([symbol(name), literal(event['when'])], event.slice('data').transform_values { |names| symbols(names) })}"
      end

      def unknown(held, keys, named)
        raise Unwritable.new("#{named} should be a mapping") unless held.is_a?(Hash)

        extra = held.keys - keys
        raise Unwritable.new("#{named} has #{extra.join(', ')}, which cannot be written in Ruby; it takes #{keys.join(', ')}") if extra.any?
      end

      def arguments(first, keys) = [*first, *keys.map { |key, held| "#{key}: #{held}" }].join(', ')

      def symbols(held)
        case held
        when Hash then "{#{held.map { |key, name| "#{key(key)} #{symbol(name)}" }.join(', ')}}"
        when Array then "[#{held.map { |name| symbol(name) }.join(', ')}]"
        else symbol(held)
        end
      end

      def symbol(name) = WORD.match?(name.to_s) ? ":#{name}" : ":#{name.to_s.inspect}"

      def key(name) = WORD.match?(name.to_s) ? "#{name}:" : "#{name.to_s.inspect}:"

      def literal(held)
        case held
        when Hash then "{#{held.map { |key, inner| "#{key(key)} #{literal(inner)}" }.join(', ')}}"
        when Array then "[#{held.map { |inner| literal(inner) }.join(', ')}]"
        else scalar(held)
        end
      end

      def scalar(held)
        return held.match?(/['\\\n]|[^[:print:]]/) ? held.inspect : "'#{held}'" if held.is_a?(String)

        written = LITERALS.find { |kind, _written| held.is_a?(kind) }
        written ? written.last.call(held) : held.inspect
      end

      def indent(text) = text.gsub(/^(?=.)/, '  ')
    end
  end
end
