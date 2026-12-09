require 'pathname'
require 'shellwords'

module VideoTools
  # The conversion logic behind `tomp4`, also used in-process by video-converter.
  #
  # Options (all optional): output, width, height, quality (nil = let the preset
  # decide, and allow the HEVC remux fast path), crop, recursive, overwrite,
  # simulate, passthrough.
  class Tomp4
    class CommandFailed < StandardError
      attr_reader :status

      def initialize(status)
        @status = status
        super("command exited with status #{status}")
      end
    end

    # Without -map, ffmpeg keeps only one audio track; map the first video and
    # every audio track ("?" so files without audio still work).
    STREAM_MAP_ARGS = ['-map', '0:v:0', '-map', '0:a?'].freeze
    PASSTHROUGH_ARGS = ['-vcodec', 'copy', '-metadata:s:v', 'language=eng', '-metadata:s:v', 'title=Video Track'].freeze
    HEVC_ARGS = (PASSTHROUGH_ARGS + ['-tag:v', 'hvc1']).freeze
    AUDIO_ARGS = ['-acodec', 'aac', '-ac', '2', '-ab', '160k'].freeze
    # No audio flags for HandBrake: the preset already selects every audio track.
    # (Passing --audio-lang-list=any on its own would cut that down to the first.)

    # out:        where tomp4's own messages go (IO-like, responds to #puts)
    # run_prefix: nil lets ffmpeg/HandBrake write straight to the terminal;
    #             a string captures their output and indents it with that prefix
    def initialize(options = {}, out: $stdout, run_prefix: nil)
      @opts = options
      @out = out
      @run_prefix = run_prefix
    end

    def convert_path(path)
      expanded = File.expand_path(path)
      if File.file?(expanded)
        convert_file(expanded)
      elsif File.directory?(expanded)
        convert_folder(expanded)
      end
    end

    def convert_folder(folder)
      Dir.glob(File.join(folder, '*')).sort.each do |entry|
        @out.puts entry
        if File.directory?(entry) && @opts[:recursive]
          convert_folder(entry)
        elsif File.file?(entry) && Media.video_file?(entry, Media::TOMP4_FOLDER_EXTENSIONS)
          convert_file(entry)
        end
      end
    end

    # Raises CommandFailed if ffmpeg/HandBrake exits non-zero.
    def convert_file(filename)
      @out.puts "\n\n  Converting #{filename}\n\n"

      begin
        probe = Probe.new(filename)
      rescue Probe::Error
        probe = nil
      end

      if probe.nil? || (probe.width.zero? && probe.height.zero?)
        @out.puts "\nCould not parse ffmpeg's output for #{filename} :-(\n\n\n"
        return
      end

      @out.puts "    Input: #{probe.width}x#{probe.height} (#{probe.video_codec})"

      target_width, target_height = target_dimensions(probe.width, probe.height)
      @out.puts "    Output: #{target_width}x#{target_height} (hevc)"

      new_filename = @opts[:output] || Pathname.new(filename).sub_ext('.mp4').to_s
      raise 'Source and target are the same' if new_filename == filename

      remux = @opts[:passthrough] || (probe.hevc? && !@opts[:width] && !@opts[:height] && !@opts[:quality])
      cmd = if remux
              remux_command(filename, new_filename, probe.hevc?)
            else
              handbrake_command(filename, new_filename, target_width, target_height)
            end

      if @opts[:simulate]
        @out.puts "\n\n   #{remux ? 'FFMPEG' : 'HandBrake'} Command: #{Shellwords.join(cmd)}\n\n"
      else
        status = Command.run(cmd, prefix: @run_prefix, out: @out)
        raise CommandFailed, status unless status.zero?
      end
    end

    private

    def target_dimensions(width, height)
      target_width = width
      target_height = height

      if @opts[:width]
        target_width = [@opts[:width], width].min
        target_height = (height * (target_width.to_f / width)).to_i
        target_height += 1 if target_height.odd?
      end

      if @opts[:height]
        target_height = [@opts[:height], height].min
        target_width = (width * (target_height.to_f / height)).to_i
        target_width += 1 if target_width.odd?
      end

      [target_width, target_height]
    end

    def remux_command(input, output, hevc)
      cmd = [Tools.require!(:ffmpeg), '-i', input, *STREAM_MAP_ARGS, *(hevc ? HEVC_ARGS : PASSTHROUGH_ARGS), *AUDIO_ARGS]
      cmd << '-y' if @opts[:overwrite]
      cmd << output
    end

    def handbrake_command(input, output, target_width, target_height)
      raise 'HandBrakeCLI required for conversion' unless HandBrake.available?

      extra = []
      if @opts[:height]
        # target_width/target_height already respect both limits and never upscale.
        extra.push('-w', target_width.to_s, '-l', target_height.to_s, '--modulus', '2', '--keep-display-aspect')
      elsif @opts[:width]
        extra.push('-w', target_width.to_s, '--modulus', '2', '--keep-display-aspect')
      end
      extra.push('-q', @opts[:quality].to_s) if @opts[:quality]
      extra.push('--crop-mode', 'custom', '--crop', @opts[:crop]) if @opts[:crop]

      [Tools.handbrake, *HandBrake.preset_args, '-i', input, *extra, '-o', output]
    end
  end
end
