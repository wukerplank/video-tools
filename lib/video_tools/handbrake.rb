module VideoTools
  module HandBrake
    PRESETS_PATH = File.join(LIBEXEC_DIR, 'UserPresets.json')
    PRESET_NAME = 'HEVC Default (1080p)'.freeze

    module_function

    def available?
      !Tools.handbrake.nil? && File.exist?(PRESETS_PATH)
    end

    def preset_args
      ['--preset-import-file', PRESETS_PATH, '-Z', PRESET_NAME]
    end
  end
end
