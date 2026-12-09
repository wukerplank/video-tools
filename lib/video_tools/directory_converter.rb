require 'pathname'
require 'tmpdir'

module VideoTools
  # The logic behind `video-converter`: walk a directory, convert non-HEVC
  # videos with Tomp4, validate, and replace originals in place.
  class DirectoryConverter
    VALIDATION_RULES = [
      {
        name: :min_filesize,
        skip_if: :ignore_too_small_result,
        check: lambda { |path, _info|
          size = path.size
          size < 1024 * 1024 ? "Converted file too small (#{size} bytes)" : :ok
        }
      },
      {
        name: :hevc_codec,
        check: lambda { |_path, info|
          Media.hevc_codec?(info[:codec]) ? :ok : "Converted file is not HEVC (codec: #{info[:codec]})"
        }
      },
      {
        name: :valid_duration,
        check: lambda { |path, _info|
          begin
            duration = Probe.new(path).duration
            duration.nil? || duration <= 0 ? 'Invalid video duration' : :ok
          rescue StandardError => e
            "Could not read video metadata: #{e.message}"
          end
        }
      }
    ].freeze

    def initialize(directory, options = {}, out: $stdout)
      @directory = Pathname.new(directory)
      @options = options
      @out = out
    end

    def process_directory
      @out.puts "Processing directory: #{@directory}"

      SafeCopy.sweep_stale_partials(@directory, recursive: @options[:recursive], out: @out)

      video_files = find_video_files
      @out.puts "Found #{video_files.length} video files"

      video_files.each { |file_path| process_video_file(file_path) }
    end

    private

    def puts(*args)
      @out.puts(*args)
    end

    def find_video_files
      return [] unless @directory.exist? && @directory.directory?

      pattern = @options[:recursive] ? '**/*' : '*'
      @directory.glob(pattern).select { |file| file.file? && Media.video_file?(file) }
    end

    def process_video_file(file_path)
      puts "Processing: #{file_path.basename}"

      begin
        video_info = extract_video_info(file_path)

        if should_skip_hevc?(video_info)
          puts "  Skipping HEVC file: #{file_path.basename}"
          return
        end

        if convert(file_path)[:success]
          puts "  Converted: #{file_path.basename}"
        else
          puts "  Conversion failed: #{file_path.basename}"
        end
      rescue StandardError => e
        puts "  Error processing #{file_path.basename}: #{e.message}"
      end
    end

    def extract_video_info(file_path)
      probe = Probe.new(file_path)
      {
        filename: file_path.basename.to_s,
        codec: probe.video_codec || 'unknown',
        width: probe.width,
        height: probe.height,
        resolution: "#{probe.width}x#{probe.height}",
        filesize: file_path.size
      }
    end

    def should_skip_hevc?(video_info)
      return false unless Media.hevc_codec?(video_info[:codec])

      width_shrinks  = @options[:width]  && video_info[:width]  && @options[:width]  < video_info[:width]
      height_shrinks = @options[:height] && video_info[:height] && @options[:height] < video_info[:height]

      !(width_shrinks || height_shrinks)
    end

    def validate_converted_file(converted_path, converted_info)
      return false unless converted_path.exist?

      VALIDATION_RULES.each do |rule|
        next if rule[:skip_if] && @options[rule[:skip_if]]

        result = rule[:check].call(converted_path, converted_info)
        next if result == :ok

        puts "    Validation failed: #{result}"
        return false
      end

      puts '    Validation passed'
      true
    end

    def convert(file_path)
      Dir.mktmpdir('video_converter_') do |temp_dir|
        temp_output_path = Pathname.new(temp_dir) / file_path.basename.sub_ext('.mp4').to_s

        tomp4_options = {
          width: @options[:width],
          height: @options[:height],
          quality: @options[:quality],
          overwrite: @options[:overwrite],
          output: temp_output_path.to_s
        }
        puts "  Debug - Options: #{tomp4_options.inspect}" if @options[:verbose]
        puts "  Debug - Temp output path: #{temp_output_path}" if @options[:verbose]

        begin
          Tomp4.new(tomp4_options, out: IndentedOutput.new(@out, '    '), run_prefix: '')
               .convert_file(file_path.to_s)
        rescue Tomp4::CommandFailed => e
          puts "  tomp4 exited with status #{e.status}"
          return { success: false, converted_info: nil }
        rescue StandardError => e
          puts "  Error executing tomp4: #{e.message}"
          return { success: false, converted_info: nil }
        end

        converted_info = temp_output_path.exist? ? place_result(file_path, temp_output_path) : nil
        { success: true, converted_info: converted_info }
      end
    end

    def place_result(file_path, temp_output_path)
      converted_info = extract_video_info(temp_output_path)
      converted_size = temp_output_path.size
      original_size = file_path.size

      if converted_size >= original_size
        puts "  Skipped: converted file not smaller than original (#{original_size} -> #{converted_size} bytes) - discarding"
        converted_info[:filename] = file_path.basename.to_s
        converted_info[:filesize] = original_size
      elsif validate_converted_file(temp_output_path, converted_info)
        target_path = file_path.sub_ext('.mp4')
        if SafeCopy.promote(temp_output_path, target_path, delete_original: file_path, out: @out)
          converted_info[:filename] = target_path.basename.to_s
          converted_info[:filesize] = target_path.size
          puts "  Replaced original with converted file: #{target_path.basename}"
        else
          # Destination write failed; original is untouched. Report as a no-op.
          converted_info[:filename] = file_path.basename.to_s
          converted_info[:filesize] = original_size
        end
      else
        final_output_path = file_path.sub_ext('.converted.mp4')
        if SafeCopy.promote(temp_output_path, final_output_path, delete_original: nil, out: @out)
          converted_info[:filename] = final_output_path.basename.to_s
          converted_info[:filesize] = final_output_path.size
          puts "  Validation failed - kept converted file as: #{final_output_path.basename}"
        end
      end

      converted_info
    end
  end
end
