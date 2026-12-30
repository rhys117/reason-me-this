# typed: strict

module ReasonMeThis
  class Blueprint
    # The inputs of a calculation, or the fields of each row of a list. A row that leaves out a field with a default is given it.
    class Fields
      #: -> void
      def initialize
        @fields = {} #: Hash[Symbol, String | Hash[Symbol, untyped]]
      end

      # one_of: is the values it may have, or the column of a table that holds them, such as 'rates.period'.
      #: (Symbol, ?default: untyped, ?optional: bool, ?one_of: (Array[Numeric] | String)?) -> void
      def number(name, default: nil, optional: false, one_of: nil) = field(name, :number, default:, optional:, one_of:)

      #: (Symbol, ?default: untyped, ?optional: bool, ?one_of: (Array[String] | String)?) -> void
      def string(name, default: nil, optional: false, one_of: nil) = field(name, :string, default:, optional:, one_of:)

      #: (Symbol, ?default: untyped, ?optional: bool) -> void
      def date(name, default: nil, optional: false) = field(name, :date, default:, optional:)

      #: (Symbol, ?default: untyped, ?optional: bool) -> void
      def time(name, default: nil, optional: false) = field(name, :time, default:, optional:)

      #: (Symbol, ?default: bool?, ?optional: bool) -> void
      def boolean(name, default: nil, optional: false) = field(name, :boolean, default:, optional:)

      # With a block, the fields each row must have. Without one, the list takes anything.
      #: (Symbol, ?default: Array[untyped]?, ?optional: bool) ?{ () [self: Fields] -> void } -> void
      def list(name, default: nil, optional: false, &block)
        type = Declared.write(:list, default:, optional:)
        return input(name, type) unless block

        row = Fields.new
        row.instance_eval(&block)
        @fields[name] = {type:, of: row.to_h}
      end

      # An input as a blueprint file writes one: input :kind, 'string, one of hall | room'.
      #: (Symbol, String) -> void
      def input(name, written)
        @fields[name] = written
      end

      #: -> Hash[Symbol, String | Hash[Symbol, untyped]]
      def to_h = @fields

      private

      #: (Symbol, Symbol, **untyped) -> void
      def field(name, type, **keys) = input(name, Declared.write(type, **keys))
    end
  end
end
