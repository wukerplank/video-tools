require 'yaml'

module VideoTools
  # video-batch settings: defaults < YAML config file < command-line flags.
  # The input and output folders are command-line only (--input/--output).
  class Config
    class Error < StandardError; end

    DEFAULT_PATH = File.join(ENV['XDG_CONFIG_HOME'] || '~/.config', 'video-tools', 'config.yml').freeze

    # Command-line only, with the flag that sets each.
    REQUIRED_FLAGS = { 'input_dir' => '--input', 'output_dir' => '--output' }.freeze

    # Settings the config file may contain, with their defaults.
    DEFAULTS = {
      'reports_dir' => '~/.local/share/video-tools/reports',
      'state_file' => '~/.local/state/video-tools/state.json',
      'lock_file' => '~/.local/state/video-tools/batch.lock',
      'min_age_minutes' => 5,
      'open_report' => true
    }.freeze

    PATH_KEYS = %w[input_dir output_dir reports_dir state_file lock_file].freeze

    attr_reader :path, :values

    # overrides: string keys from the command line; nil values are ignored.
    def self.load(path: nil, overrides: {})
      explicit = !path.nil?
      path = File.expand_path(path || DEFAULT_PATH)

      file_values = {}
      if File.exist?(path)
        file_values = YAML.safe_load(File.read(path)) || {}
        raise Error, "#{path} must contain a mapping of settings" unless file_values.is_a?(Hash)

        file_values = file_values.transform_keys(&:to_s)
        misplaced = file_values.keys & REQUIRED_FLAGS.keys
        unless misplaced.empty?
          raise Error, "#{misplaced.join(' and ')} can't be set in #{path}; pass " \
                       "#{misplaced.map { |k| REQUIRED_FLAGS[k] }.join(' and ')} on the command line instead"
        end

        unknown = file_values.keys - DEFAULTS.keys
        raise Error, "Unknown setting(s) in #{path}: #{unknown.join(', ')}" unless unknown.empty?
      elsif explicit
        raise Error, "Config file not found: #{path}"
      end

      new(path, DEFAULTS.merge(file_values).merge(overrides.reject { |_k, v| v.nil? }))
    rescue Psych::SyntaxError => e
      raise Error, "Could not parse #{path}: #{e.message}"
    end

    def initialize(path, values)
      @path = path
      @values = values.dup
      PATH_KEYS.each { |key| @values[key] = File.expand_path(@values[key]) if @values[key] }
      validate!
    end

    PATH_KEYS.each { |key| define_method(key) { @values[key] } }

    def min_age_minutes
      @values['min_age_minutes']
    end

    def open_report?
      @values['open_report'] ? true : false
    end

    private

    def validate!
      missing = REQUIRED_FLAGS.reject { |key, _flag| @values[key] }.values
      raise Error, "#{missing.join(' and ')} #{missing.size == 1 ? 'is' : 'are'} required" unless missing.empty?
      unless @values['min_age_minutes'].is_a?(Integer) && @values['min_age_minutes'] >= 0
        raise Error, 'min_age_minutes must be a whole number >= 0'
      end
    end
  end
end
