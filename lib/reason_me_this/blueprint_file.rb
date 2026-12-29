module ReasonMeThis
  # A blueprint kept as YAML, or as a Ruby file, which is run for the blueprint it ends with.
  class BlueprintFile
    def initialize(path)
      @path = path
    end

    def yaml = ruby? ? built.yaml : File.read(@path)

    # The examples a Ruby file gives, as a cases file, or nil.
    def cases = (built.cases_yaml if ruby?)

    def examples? = ruby? && built.cases.any?

    private

    def ruby? = @path.end_with?('.rb')

    def built
      @built ||= evaluated.tap do |blueprint|
        next if blueprint.is_a?(Blueprint)

        raise Unreadable.new("#{@path} should end with the blueprint it builds, a ReasonMeThis::Blueprint, not #{blueprint.inspect}")
      end
    end

    def evaluated
      Module.new.module_eval(File.read(@path), @path)
    rescue ScriptError, StandardError => e
      line = e.backtrace_locations&.find { |location| location.path == @path }&.lineno
      raise Unreadable.new("#{@path} could not be run: #{e.class}: #{e.message}#{" (line #{line})" if line}")
    end
  end
end
