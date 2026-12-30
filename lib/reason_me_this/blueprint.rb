# typed: strict

require 'time'
require 'reason_me_this/blueprint/declared'
require 'reason_me_this/blueprint/fields'
require 'reason_me_this/blueprint/rules'
require 'reason_me_this/blueprint/calculation'

module ReasonMeThis
  # A blueprint written in Ruby. It builds the document a blueprint file holds, so it is pushed, checked and run
  # as one is.
  class Blueprint
    #: { () [self: Blueprint] -> void } -> Blueprint
    def self.define(&block)
      blueprint = new
      blueprint.instance_eval(&block)
      blueprint
    end

    # The document with text for every name, and a time as the ISO 8601 text a blueprint file holds one as.
    #: (untyped) -> untyped
    def self.plain(value)
      case value
      when Hash then value.to_h { |key, held| [key.to_s, plain(held)] }
      when Array then value.map { |held| plain(held) }
      when Symbol then value.to_s
      when Time then value.iso8601
      else value
      end
    end

    #: -> void
    def initialize
      @description = nil #: String?
      @imports = [] #: Array[String]
      @tables = {} #: Hash[Symbol, Array[Hash[Symbol, untyped]] | Hash[Symbol, untyped]]
      @functions = {} #: Hash[String, String | Hash[Symbol, String]]
      @calculations = {} #: Hash[Symbol, Calculation]
    end

    # A path to a blueprint file, or the name of a blueprint the service or the engine knows. One imported by name is the
    # version in force on the day of the run, or always the same one with version.
    #: (*(String | Symbol), ?version: (Integer | String)?) -> void
    def import(*names, version: nil)
      imports = names.map(&:to_s)
      raise ArgumentError.new("write #{imports.join(', ')} as import 'rates', version: 3") if imports.any? { |name| name.include?('@') }
      raise ArgumentError.new("import #{imports.join(', ')} one at a time to give a version") if version && imports.size > 1

      @imports.concat(version ? ["#{imports.first}@#{version}"] : imports)
    end

    # What the blueprint is for, in words.
    #: (String) -> void
    def description(text)
      @description = text
    end

    # A list of rows, or a grid with its columns named once and a list of cells for each row, nil for a blank one.
    #: (Symbol, ?Array[Hash[Symbol, untyped]]?, ?columns: Array[Symbol]?, ?rows: Array[Array[untyped]]?) -> void
    def table(name, listed = nil, columns: nil, rows: nil)
      @tables[name] = listed || {columns:, rows:}
    end

    # A formula with a name and what it takes, such as less(amount, percent), for other formulas to call.
    #: (String, String, ?description: String?) -> void
    def function(signature, formula, description: nil)
      @functions[signature] = description ? {description:, value: formula} : formula
    end

    # The first calculation is the one run when none is named.
    #: (Symbol) { () [self: Calculation] -> void } -> void
    def calculation(name, &block)
      calculation = Calculation.new
      calculation.instance_eval(&block)
      @calculations[name] = calculation
    end

    #: -> Hash[String, untyped]
    def to_h
      document = {description: @description, imports: @imports, tables: @tables, functions: @functions}.reject { |_key, held| held.nil? || held.empty? }
      Blueprint.plain({**document, calculations: @calculations.transform_values(&:to_h)})
    end

    #: -> String
    def yaml = written(to_h)

    # The examples its calculations give, as the cases a cases file holds.
    #: -> Array[Hash[String, untyped]]
    def cases
      default = @calculations.keys.first
      Blueprint.plain(@calculations.flat_map do |name, calculation|
        calculation.examples.map { |example| name == default ? example : {**example, calculation: name} }
      end)
    end

    #: -> String
    def cases_yaml = written(cases)

    private

    #: (untyped) -> String
    def written(document)
      require 'reason_me_this/blueprint/yaml'
      Yaml.write(document)
    end
  end
end
