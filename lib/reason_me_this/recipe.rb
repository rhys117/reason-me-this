module ReasonMeThis
  Recipe = Data.define(:blueprint, :version, :as_of, :calculation, :facts, :savings, :hooks, :handlers, :receipts) do
    def self.build(with:, version:, calculation:, &steps)
      builder = Recipe::Builder.new
      builder.instance_eval(&steps) if steps
      choices = {version:, 'a version block': builder.version, as_of: builder.as_of}.compact
      raise ArgumentError.new("#{with}: give one of #{choices.keys.join(' and ')}, not both") if choices.size > 1

      new(blueprint: with, version: builder.version || proc { version }, as_of: builder.as_of || proc {}, calculation:,
          facts: builder.facts || proc { {} }, savings: builder.savings, hooks: builder.hooks, handlers: builder.handlers, receipts: builder.receipts)
    end
  end

  class Recipe
    class Builder
      attr_reader :savings, :hooks, :handlers, :receipts

      def initialize
        @savings = []
        @hooks = []
        @handlers = {}
      end

      def facts(&given)
        @facts = given if given
        @facts
      end

      # The version to run, worked out as facts are, or the latest when it is nil.
      def version(&given)
        @version = given if given
        @version
      end

      # The day whose version to run, worked out as facts are, or today when it is nil.
      def as_of(&given)
        @as_of = given if given
        @as_of
      end

      def saves(**) = savings << Saving.of(**)

      def after(&hook) = hooks << hook

      def on(event, &handler) = (handlers[event.to_sym] ||= []) << handler

      def keeps_receipts = @receipts = true
    end
  end
end
