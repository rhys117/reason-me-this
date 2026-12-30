# typed: strict

require 'bigdecimal'
require 'date'

module ReasonMeThis
  class Blueprint
    # An input or an output as a blueprint file writes one, its type and then what else is said of it:
    # string, one of hall | room, default hall.
    module Declared
      PARTS = /(?:"[^"]*"|\[[^\]]*\]|[^,"\[]|["\[])+/ #: Regexp
      WORDS = /(?:"[^"]*"|[^|"]|")+/ #: Regexp
      # Text with none of the marks that part an input's words, nor a dot, which names a column.
      PLAIN = /\A[^\s,|"\[.](?:[^,|"\[.]*[^\s,|"\[.])?\z/ #: Regexp

      #: (Symbol, ?one_of: (Array[untyped] | String)?, ?optional: bool, ?default: untyped) -> String
      def self.write(type, one_of: nil, optional: false, default: nil)
        words = one_of.is_a?(Array) ? one_of.map { |word| value(word) }.join(' | ') : one_of
        [type, words && "one of #{words}", optional ? 'optional' : nil, default.nil? ? nil : "default #{value(Blueprint.plain(default))}"].compact.join(', ')
      end

      #: (untyped) -> String
      def self.value(held)
        case held
        when [] then 'none'
        when String then PLAIN.match?(held) ? held : quoted(held)
        else flow(held)
        end
      end

      #: (untyped) -> String
      def self.flow(held)
        case held
        when Array then "[#{held.map { |inner| flow(inner) }.join(', ')}]"
        when Hash then "{#{held.map { |key, inner| "#{key}: #{flow(inner)}" }.join(', ')}}"
        when Float, BigDecimal then BigDecimal(held.to_s).to_s('F')
        when String then quoted(held)
        else held.to_s
        end
      end

      #: (String) -> String
      def self.quoted(text)
        raise ArgumentError.new("an input cannot have #{text.inspect} among its words: it has a double quote") if text.include?('"')

        %("#{text}")
      end

      # The type and the keys its method takes, or nothing when it says what they cannot.
      #: (untyped) -> [Symbol, Hash[Symbol, untyped]]?
      def self.read(written)
        type, *options = written.to_s.scan(PARTS).map { |part| part.to_s.strip }
        keys = options.to_h do |option|
          case option
          when 'optional' then [:optional, true]
          when /\Aone of\s+(.+)\z/m then [:one_of, words(type, Regexp.last_match(1).to_s)]
          when /\Adefault\s+(.+)\z/m then [:default, read_value(type, Regexp.last_match(1).to_s)]
          else return nil
          end
        end
        [type.to_s.to_sym, keys]
      end

      #: (String?, String) -> untyped
      def self.words(type, written)
        written.match?(/\A[a-z_]\w*\.[a-z_]\w*\z/i) ? written : written.scan(WORDS).map { |word| read_value(type, word.to_s.strip) }
      end

      #: (String?, String) -> untyped
      def self.read_value(type, written)
        return written == 'none' ? [] : Yaml.read(written) if type == 'list'

        written.match?(/\A"[^"]*"\z/) ? written[1..-2] : typed(type, written)
      end

      # A word its type does not fit stays as it is, for the service or the engine to refuse.
      #: (String?, String) -> untyped
      def self.typed(type, written)
        case [type, written]
        in ['number', /\A-?\d+\z/] then Integer(written, 10)
        in ['number', /\A-?\d+\.\d+\z/] then BigDecimal(written)
        in ['boolean', 'true' | 'false'] then written == 'true'
        in ['date', /\A\d{4}-\d\d-\d\d\z/] then Date.iso8601(written)
        else written
        end
      end

      private_class_method :value, :flow, :quoted, :words, :read_value, :typed
    end
  end
end
