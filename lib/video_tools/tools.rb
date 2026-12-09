module VideoTools
  # Locates the external binaries. cron starts jobs with a minimal PATH
  # (/usr/bin:/bin), so the Homebrew locations are appended when missing.
  # Appending (not prepending) keeps any ffmpeg the user put earlier on PATH.
  module Tools
    EXTRA_PATHS = %w[/opt/homebrew/bin /usr/local/bin].freeze

    class Missing < StandardError; end

    module_function

    def ensure_path!
      parts = ENV['PATH'].to_s.split(':')
      missing = EXTRA_PATHS.reject { |dir| parts.include?(dir) }
      ENV['PATH'] = (parts + missing).join(':') unless missing.empty?
    end

    def which(name)
      ENV['PATH'].to_s.split(':').each do |dir|
        candidate = File.join(dir, name)
        return candidate if File.file?(candidate) && File.executable?(candidate)
      end
      nil
    end

    def ffmpeg
      @ffmpeg ||= which('ffmpeg')
    end

    def ffprobe
      @ffprobe ||= which('ffprobe')
    end

    def handbrake
      @handbrake ||= which('HandBrakeCLI')
    end

    def require!(name)
      path = public_send(name)
      raise Missing, "#{name} not found on PATH" unless path

      path
    end
  end
end

VideoTools::Tools.ensure_path!
