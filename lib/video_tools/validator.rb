module VideoTools
  # Quality control for a staged video-batch output, before anything is moved
  # or deleted. Returns a list of problems (empty = pass).
  module Validator
    MIN_SIZE = 1024 * 1024
    DURATION_TOLERANCE = 2.0

    module_function

    def check(staged_path, source:, expected_subtitles:)
      return ['output file is missing'] unless File.exist?(staged_path)

      begin
        output = Probe.new(staged_path)
      rescue Probe::Error => e
        return ["output is not readable by ffprobe (#{e.message})"]
      end

      problems = []
      problems << "container is #{output.format_name}, not MP4" unless output.format_name.split(',').include?('mp4')
      problems << "video codec is #{output.video_codec.inspect}, not hevc" unless output.video_codec == 'hevc'

      duration = output.duration.to_f
      if duration <= 0
        problems << 'output has no duration'
      elsif source.duration && (duration - source.duration).abs > DURATION_TOLERANCE
        problems << format('duration differs by %.1fs (%.1fs vs %.1fs)', duration - source.duration, duration,
                           source.duration)
      end

      size = File.size(staged_path)
      problems << "output is only #{size} bytes" if size < MIN_SIZE
      unless Encoder.size_ok?(size, source.size)
        problems << "output (#{size} bytes) is over #{(Encoder::SIZE_LIMIT * 100).round}% of the original (#{source.size} bytes)"
      end

      source_audio = source.audio_streams.size
      if source_audio.positive? && output.audio_streams.size != source_audio
        problems << "#{output.audio_streams.size} audio tracks, expected #{source_audio}"
      end

      if output.subtitle_streams.size != expected_subtitles
        problems << "#{output.subtitle_streams.size} subtitle tracks, expected #{expected_subtitles}"
      end

      problems
    end
  end
end
