require 'json'
require 'open3'

module VideoTools
  # One ffprobe call (JSON) with convenience readers.
  class Probe
    class Error < StandardError; end

    attr_reader :path, :data

    def initialize(path)
      @path = path.to_s
      raise Error, "File not found: #{@path}" unless File.exist?(@path)

      out, _err, status = Open3.capture3(
        Tools.require!(:ffprobe), '-v', 'quiet', '-print_format', 'json',
        '-show_format', '-show_streams', @path
      )
      raise Error, "ffprobe could not read #{@path}" unless status.success?

      @data = JSON.parse(out)
    rescue JSON::ParserError => e
      raise Error, "ffprobe returned invalid JSON for #{@path}: #{e.message}"
    end

    def streams
      @data['streams'] || []
    end

    def format
      @data['format'] || {}
    end

    def format_name
      format['format_name'].to_s
    end

    def video_streams
      streams.select do |s|
        s['codec_type'] == 'video' && s.dig('disposition', 'attached_pic').to_i != 1
      end
    end

    def video_stream
      video_streams.first
    end

    def audio_streams
      streams.select { |s| s['codec_type'] == 'audio' }
    end

    def subtitle_streams
      streams.select { |s| s['codec_type'] == 'subtitle' }
    end

    def video?
      !video_stream.nil?
    end

    def width
      video_stream ? video_stream['width'].to_i : 0
    end

    def height
      video_stream ? video_stream['height'].to_i : 0
    end

    def video_codec
      video_stream && video_stream['codec_name']
    end

    def hevc?
      video_streams.any? { |s| s['codec_name'] == 'hevc' }
    end

    def duration
      value = format['duration'] || (video_stream && video_stream['duration'])
      value && value.to_f
    end

    def size
      (format['size'] || File.size(@path)).to_i
    end

    def bit_rate
      value = format['bit_rate']
      value && value.to_i
    end

    def video_bit_rate
      value = video_stream && video_stream['bit_rate']
      value ? value.to_i : nil
    end

    def bit_depth
      stream = video_stream
      return nil unless stream

      raw = stream['bits_per_raw_sample'].to_i
      return raw if raw.positive?

      case stream['pix_fmt'].to_s
      when /12(le|be)\z/ then 12
      when /10(le|be)\z/ then 10
      when '' then nil
      else 8
      end
    end

    def hdr
      case video_stream && video_stream['color_transfer']
      when 'smpte2084' then 'HDR10 (PQ)'
      when 'arib-std-b67' then 'HLG'
      else dolby_vision? ? 'Dolby Vision' : 'SDR'
      end
    end

    def color_description
      stream = video_stream || {}
      parts = %w[color_primaries color_transfer color_space].map { |k| stream[k] }.compact
      parts.empty? ? nil : parts.join(' / ')
    end

    def dolby_vision?
      video_streams.any? do |s|
        %w[dvh1 dvhe dva1 dvav].include?(s['codec_tag_string'].to_s) ||
          Array(s['side_data_list']).any? { |sd| sd['side_data_type'].to_s =~ /dovi|dolby vision/i }
      end
    end

    def self.language(stream)
      tag = (stream['tags'] || {})['language']
      tag.nil? || tag.empty? ? 'und' : tag
    end

    # MKV stores track names in "title"; MP4 (and HandBrake's --subname) in
    # "handler_name", which otherwise holds generic values like "SoundHandler".
    def self.title(stream)
      tags = stream['tags'] || {}
      handler = tags['handler_name']
      handler = nil if handler.to_s =~ /handler\z/i
      tags['title'] || handler
    end

    # Plain-data snapshot for the run journal and the report.
    def summary
      v = video_stream || {}
      {
        'path' => @path,
        'format' => format_name,
        'duration' => duration,
        'size' => size,
        'bit_rate' => bit_rate,
        'video' => {
          'codec' => v['codec_name'],
          'profile' => v['profile'],
          'width' => width,
          'height' => height,
          'bit_depth' => bit_depth,
          'pix_fmt' => v['pix_fmt'],
          'hdr' => hdr,
          'color' => color_description,
          'bit_rate' => video_bit_rate
        },
        'audio' => audio_streams.map do |s|
          { 'codec' => s['codec_name'], 'channels' => s['channels'], 'layout' => s['channel_layout'],
            'language' => Probe.language(s), 'title' => Probe.title(s) }
        end,
        'subtitles' => subtitle_streams.map do |s|
          { 'codec' => s['codec_name'], 'language' => Probe.language(s), 'title' => Probe.title(s),
            'forced' => s.dig('disposition', 'forced').to_i == 1 }
        end
      }
    end
  end
end
