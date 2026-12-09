require 'open3'

module VideoTools
  module HandBrake
    PRESETS_PATH = File.join(LIBEXEC_DIR, 'UserPresets.json')
    PRESET_NAME = 'HEVC Default (1080p)'.freeze

    class PresetError < StandardError; end

    module_function

    def available?
      !Tools.handbrake.nil? && File.exist?(PRESETS_PATH)
    end

    def preset_args
      ['--preset-import-file', PRESETS_PATH, '-Z', PRESET_NAME]
    end

    # Asks HandBrake itself whether the preset loads. A corrupt file or a
    # renamed preset otherwise only shows up as "Invalid preset" on every encode.
    def verify_preset!
      raise PresetError, "HandBrake preset file not found: #{PRESETS_PATH}" unless File.file?(PRESETS_PATH)

      out, _status = Open3.capture2e(Tools.require!(:handbrake), '--preset-import-file', PRESETS_PATH, '--preset-list')
      return if out.lines.any? { |line| line.strip == PRESET_NAME }

      raise PresetError, "HandBrake could not load the preset \"#{PRESET_NAME}\" from #{PRESETS_PATH} " \
                         '(is the file valid JSON, and is the preset still called that?)'
    end
  end
end
