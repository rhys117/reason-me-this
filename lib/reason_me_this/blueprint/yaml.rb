# typed: false

require 'bigdecimal'
require 'yaml'

module ReasonMeThis
  class Blueprint
    # Reads and writes a blueprint's document as the YAML a blueprint file holds. Written, a decimal as the exact number it is, and a
    # value used twice in full both times, since a blueprint may not have an alias.
    class Yaml < Psych::Visitors::YAMLTree
      class Exact < Psych::ScalarScanner
        def tokenize(text)
          read = super
          read.is_a?(Float) && text.match?(/\A[-+]?\d[\d_]*\.\d+\z/) ? BigDecimal(text.delete('_')) : read
        end
      end

      WORDS = /\A(y|yes|n|no|on|off)\z/i

      # Reads a blueprint file's document as the engine does: decimals exactly, dates as dates, every key as text, and on, yes
      # and no as names anywhere but in a table.
      def self.read(yaml)
        tree = Psych.parse(yaml) or return
        tree.grep(Psych::Nodes::Mapping).each { |mapping| mapping.children.each_slice(2) { |key, _held| key.quoted = true if key.scalar? } }
        names(tree.root).each { |word| word.quoted = true }
        loader = Psych::ClassLoader::Restricted.new(%w[Date Time], [])
        Psych::Visitors::ToRuby.new(Exact.new(loader), loader).accept(tree)
      end

      def self.names(root)
        return [] unless root.mapping?

        parts = root.children.each_slice(2).reject { |key, _held| key.value == 'tables' }
        parts.flat_map { |_key, held| held.grep(Psych::Nodes::Scalar) }.select { |word| word.plain && WORDS.match?(word.value) }
      end
      private_class_method :names

      def self.write(document)
        tree = create
        tree << document
        tree.tree.yaml(nil, line_width: -1).delete_prefix("---\n")
      end

      def register(_target, node) = node

      # A list of words, or a row of a table, on one line.
      def visit_Array(list) # rubocop:disable Naming/MethodName
        return super if list.empty? || list.any? { |held| held.is_a?(Hash) || held.is_a?(Array) }

        @emitter.start_sequence(nil, nil, true, Psych::Nodes::Sequence::FLOW)
        list.each { |held| accept(held) }
        @emitter.end_sequence
      end

      def visit_BigDecimal(decimal) # rubocop:disable Naming/MethodName
        @emitter.scalar(decimal.to_s('F'), nil, nil, true, false, Psych::Nodes::Scalar::PLAIN)
      end
    end
  end
end
