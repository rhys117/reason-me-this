# typed: strict

module ReasonMeThis
  class Blueprint
    # A calculation: its inputs, its steps in the order they run, and what it hands back.
    class Calculation
      #: -> void
      def initialize
        @description = nil #: String?
        @inputs = Fields.new #: Fields
        @requires = [] #: Array[String | Hash[String, String]]
        @ensures = [] #: Array[String | Hash[String, String]]
        @steps = {} #: Hash[Symbol, untyped]
        @outputs = [] #: Array[Symbol | Hash[Symbol, String]]
        @events = {} #: Hash[Symbol, untyped]
        @examples = [] #: Array[Hash[Symbol, untyped]]
      end

      #: Array[Hash[Symbol, untyped]]
      attr_reader :examples

      # What the calculation works out, in words.
      #: (String) -> void
      def description(text)
        @description = text
      end

      #: { () [self: Fields] -> void } -> void
      def inputs(&block)
        @inputs.instance_eval(&block)
      end

      # A condition on the inputs. Facts that do not meet it are refused, with say as the reason.
      #: (String, ?say: String?) -> void
      def requires(condition, say: nil)
        @requires << (say ? {say => condition} : condition)
      end

      # A condition true of every answer. A run that breaks it fails rather than give a wrong one.
      #: (String, ?say: String?) -> void
      def ensures(condition, say: nil)
        @ensures << (say ? {say => condition} : condition)
      end

      # What a step works out, as a blueprint file writes it: a formula, or a phrase such as lookup hourly in rates by period.
      # What a run, an update or a repeat is given goes beside it, and when: runs the step only while that is true, with else:
      # its value when it is not. A kind of step a licensed engine adds is a mapping of its name to what it takes.
      #: (Symbol, String | Numeric | bool | Hash[Symbol, untyped], ?with: Hash[Symbol, String | Numeric | bool]?, ?position: Symbol?,
      #|  ?carry: Hash[Symbol, Symbol]?, ?start: Hash[Symbol, String | Numeric | bool]?, ?earlier: Symbol?, ?times: (String | Integer)?,
      #|  ?until: Symbol?, ?limit: Integer?, ?when: String?, ?else: (String | Numeric | bool)?) -> void
      def step(name, value, with: nil, position: nil, carry: nil, start: nil, earlier: nil, times: nil, until: nil, limit: nil, when: nil, else: nil)
        given = binding
        beside = {with:, position:, carry:, start:, earlier:, times:, until: given.local_variable_get(:until), limit:,
                  when: given.local_variable_get(:when), else: given.local_variable_get(:else)}.compact
        return add(name, {**value, **beside}) if value.is_a?(Hash)

        add(name, beside.empty? ? value : {value:, **beside})
      end

      #: (Symbol, ?pick: Symbol, ?otherwise: (String | Numeric | bool)?, ?when: String?, ?else: (String | Numeric | bool)?)
      #|  { () [self: Rules] -> void } -> void
      def rules(name, pick: :first, otherwise: nil, when: nil, else: nil, &block)
        given = binding
        rules = Rules.new
        rules.instance_eval(&block)
        add(name, {pick:, rules: rules.to_h, otherwise:, when: given.local_variable_get(:when), else: given.local_variable_get(:else)}.compact)
      end

      #: (Symbol, ?from: String?, ?to: String?, ?over: Symbol?, ?without: untyped, ?at_hours: (Array[Integer] | String)?, ?at_times: String?,
      #|  ?within: untyped, ?after: untyped, ?when: String?, ?else: (String | Numeric | bool)?) -> void
      def slice(name, from: nil, to: nil, over: nil, without: nil, at_hours: nil, at_times: nil, within: nil, after: nil, when: nil, else: nil)
        given = binding
        slice = {from:, to:, over:, without:, at_hours:, at_times:, within:, after:}.compact
        add(name, {slice:, when: given.local_variable_get(:when), else: given.local_variable_get(:else)}.compact)
      end

      #: (*Symbol) -> void
      def outputs(*names)
        @outputs.concat(names)
      end

      # An output held to a type: a run fails when the value is of another, or blank without optional.
      #: (Symbol, Symbol, ?optional: bool) -> void
      def output(name, type, optional: false)
        @outputs << {name => Declared.write(type, optional:)}
      end

      # An event set off when the condition is true, carrying the outputs unless data names what it carries.
      #: (Symbol, String, ?data: Array[Symbol]?) -> void
      def event(name, condition, data: nil)
        raise ArgumentError.new("event #{name} is there twice; give each its own name") if @events.key?(name)

        @events[name] = data ? {when: condition, data:} : condition
      end

      # A worked example: facts with the outputs they should give, any of them, and the events they should set off, or words
      # from the reason they are refused. on: is the day it runs on, which chooses the versions of what the blueprint imports;
      # without it, today.
      #: (String, ?expect: Hash[Symbol, untyped]?, ?refused: String?, ?facts: Hash[Symbol, untyped], ?events: Array[Symbol]?, ?on: Date?) -> void
      def example(name, expect: nil, refused: nil, facts: {}, events: nil, on: nil)
        @examples << {name:, facts:, expect:, refused:, events:, on:}.compact
      end

      #: -> Hash[Symbol, untyped]
      def to_h
        {description: @description, inputs: @inputs.to_h, requires: @requires, steps: @steps, outputs: @outputs, ensures: @ensures,
         events: @events}.reject { |key, held| key != :steps && (held.nil? || held.empty?) }
      end

      private

      #: (Symbol, untyped) -> void
      def add(name, step)
        raise ArgumentError.new("step #{name} is there twice; give each its own name") if @steps.key?(name)

        @steps[name] = step
      end
    end
  end
end
