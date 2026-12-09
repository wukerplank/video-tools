module VideoTools
  # File-type knowledge shared by all three tools.
  module Media
    VIDEO_EXTENSIONS = %w[.mp4 .mkv .avi .mov .wmv .flv .webm .m4v .3gp .ogv .mpg .mpeg .divx].freeze
    # tomp4's folder mode skips .mp4: the output would have the same name as the input.
    TOMP4_FOLDER_EXTENSIONS = (VIDEO_EXTENSIONS - %w[.mp4]).freeze
    SUBTITLE_EXTENSIONS = %w[.srt .ass .ssa .vtt].freeze
    HEVC_CODECS = %w[hevc h265 x265 hevc_videotoolbox].freeze

    module_function

    def video_file?(path, extensions = VIDEO_EXTENSIONS)
      extensions.include?(File.extname(path.to_s).downcase)
    end

    def subtitle_file?(path)
      SUBTITLE_EXTENSIONS.include?(File.extname(path.to_s).downcase)
    end

    def hevc_codec?(codec)
      return false unless codec

      HEVC_CODECS.any? { |hevc| codec.downcase.include?(hevc) }
    end
  end
end
