require 'digest'
require 'json'

module VideoTools
  # Looks at the immediate subfolders of the input directory and decides what
  # each one is: still downloading, empty, a multi-video pack, or one movie.
  class Scanner
    IGNORED_NAMES = /\A(?:@eaDir|#recycle|#snapshot|\.Trash.*|\..*)\z/.freeze
    INCOMPLETE_SUFFIXES = %w[.part .!qb .tmp .crdownload .aria2].freeze
    SAMPLE_PATTERN = /(?:^|[\W_])sample(?:[\W_]|$)/i.freeze
    SAMPLE_MAX_BYTES = 150 * 1024 * 1024
    SAMPLE_MAX_SHARE = 0.10

    FileInfo = Struct.new(:path, :rel, :size, :mtime, keyword_init: true)

    # kind: :in_progress, :no_video, :multiple_videos or :single
    Candidate = Struct.new(:folder, :name, :kind, :reason, :videos, :main_video, :samples, :subtitles,
                           :fingerprint, keyword_init: true)

    def initialize(input_dir, min_age_minutes:, now: Time.now)
      @input_dir = input_dir
      @min_age = min_age_minutes * 60
      @now = now
    end

    def folders
      Dir.children(@input_dir).sort
         .reject { |name| name =~ IGNORED_NAMES }
         .map { |name| File.join(@input_dir, name) }
         .select { |path| File.directory?(path) }
    end

    def inspect_folder(folder)
      files = list_files(folder)
      name = File.basename(folder)

      if (busy = files.find { |f| incomplete_marker?(f) })
        return Candidate.new(folder: folder, name: name, kind: :in_progress,
                             reason: "incomplete download (#{busy.rel})")
      end
      if (recent = files.find { |f| recently_modified?(f) })
        return Candidate.new(folder: folder, name: name, kind: :in_progress,
                             reason: "modified less than #{@min_age / 60} minutes ago (#{recent.rel})")
      end

      videos = files.select { |f| Media.video_file?(f.path) }
      return Candidate.new(folder: folder, name: name, kind: :no_video, reason: 'no video files') if videos.empty?

      main_videos, samples = split_samples(videos)
      subtitles = files.select { |f| Media.subtitle_file?(f.path) }.sort_by(&:rel)

      candidate = Candidate.new(folder: folder, name: name, videos: main_videos, samples: samples,
                                subtitles: subtitles,
                                fingerprint: fingerprint(name, main_videos, subtitles))
      if main_videos.size > 1
        candidate.kind = :multiple_videos
        candidate.reason = "multiple videos (#{main_videos.size})"
      else
        candidate.kind = :single
        candidate.main_video = main_videos.first
      end
      candidate
    end

    private

    # All non-hidden files below the folder, skipping NAS system folders.
    def list_files(folder)
      Dir.glob('**/*', base: folder).sort.each_with_object([]) do |rel, acc|
        next if rel.split('/').any? { |part| part =~ IGNORED_NAMES }

        path = File.join(folder, rel)
        stat = File.stat(path)
        next unless stat.file?

        acc << FileInfo.new(path: path, rel: rel, size: stat.size, mtime: stat.mtime)
      rescue Errno::ENOENT
        next # vanished while scanning
      end
    end

    def incomplete_marker?(file)
      name = file.rel.downcase
      INCOMPLETE_SUFFIXES.any? { |suffix| name.end_with?(suffix) }
    end

    def recently_modified?(file)
      (@now - file.mtime) < @min_age
    end

    # Drops sample clips, but only when one video clearly dominates.
    def split_samples(videos)
      return [videos, []] if videos.size < 2

      largest = videos.map(&:size).max
      videos.partition do |video|
        !(video.rel =~ SAMPLE_PATTERN && video.size < SAMPLE_MAX_BYTES && video.size < largest * SAMPLE_MAX_SHARE)
      end
    end

    def fingerprint(name, videos, subtitles)
      parts = [name,
               videos.map { |v| [v.rel, v.size, v.mtime.to_i] },
               subtitles.map { |s| [s.rel, s.mtime.to_i] }]
      Digest::SHA256.hexdigest(JSON.generate(parts))[0, 20]
    end
  end
end
