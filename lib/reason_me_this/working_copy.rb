module ReasonMeThis
  # The blueprints an app keeps in its own code, a folder for each with a file for each version, named for its number and the
  # day it takes effect: NAME/v1.rb, NAME/v2-2026-07-01.yml. The examples of version 2 are in v2.cases.yml, or in its Ruby.
  class WorkingCopy
    FOLDER = 'config/blueprints'.freeze
    VERSION = /\Av(?<number>[1-9]\d*)(?:-(?<day>\d{4}-\d{2}-\d{2}))?\.(?:rb|ya?ml)\z/
    CASES = /\Av[1-9]\d*\.cases\.yml\z/

    Version = Data.define(:name, :number, :day, :path)

    def initialize(folder = FOLDER)
      @folder = folder
    end

    # Each version as {name:, version:, effective_from:, yaml:, cases:}, read afresh so that an edit counts at once.
    def blueprints
      found = versions.map { |version| read(version) }
      raise Unreadable.new("there are no blueprints in #{@folder}; one is #{File.join(@folder, 'NAME', 'v1.yml')}") if found.empty?

      found
    end

    # By name, and then by number.
    def versions = files.map { |file| version(file) }.sort_by { |version| [version.name, version.number] }

    def of(name) = versions.select { |version| version.name == name.to_s }

    # The one that runs on a day, or else the first there will be.
    def in_force(name, day)
      begun = of(name).select { |version| version.day.to_s <= day }
      begun.max_by { |version| [version.day.to_s, version.number] } || of(name).min_by { |version| [version.day, version.number] }
    end

    def include?(name, number = nil) = of(name).any? { |version| number.nil? || version.number.to_s == number.to_s }

    def path(name, number, day, type) = File.join(@folder, name, "#{["v#{number}", *day].join('-')}#{type}")

    def cases_path(name, number) = File.join(@folder, name, "v#{number}.cases.yml")

    private

    def files
      names = Dir.glob('*/*.{rb,yml,yaml}', base: @folder).sort.reject { |file| File.basename(file).match?(CASES) }
      misnamed = names.find { |file| !File.basename(file).match?(VERSION) } or return names

      raise Unreadable.new("#{File.join(@folder, misnamed)} should be named for its version and the day it takes effect, " \
        "such as v1#{File.extname(misnamed)} or v2-2026-07-01#{File.extname(misnamed)}")
    end

    def version(file)
      named = File.basename(file).match(VERSION)
      Version.new(name: File.dirname(file), number: Integer(named[:number], 10), day: named[:day], path: File.join(@folder, file))
    end

    def read(version)
      written = BlueprintFile.new(version.path)
      beside = cases_path(version.name, version.number)
      {name: version.name, version: version.number, effective_from: version.day, yaml: written.yaml,
       cases: File.exist?(beside) ? File.read(beside) : written.cases}.compact
    end
  end
end
