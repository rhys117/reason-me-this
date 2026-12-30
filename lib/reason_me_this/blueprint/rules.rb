# typed: strict

module ReasonMeThis
  class Blueprint
    # The rules of a rules step, in the order they are tried.
    class Rules
      #: -> void
      def initialize
        @rules = {} #: Hash[Symbol, untyped]
      end

      # A rule without a value gives its name.
      #: (Symbol, String | bool, ?value: (String | Numeric | bool)?) -> void
      def rule(name, condition, value: nil)
        @rules[name] = value.nil? ? condition : {when: condition, value:}
      end

      #: -> Hash[Symbol, untyped]
      def to_h = @rules
    end
  end
end
