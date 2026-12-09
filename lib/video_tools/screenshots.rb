require 'open3'

module VideoTools
  # Matched frames from two files for the before/after view in the report.
  # HDR frames are not tone-mapped, so they look washed out in the browser.
  module Screenshots
    PERCENTS = [15, 35, 55, 75, 90].freeze
    MAX_WIDTH = 1280

    module_function

    # Returns [{ 'pct' => 15, 'orig' => 'images/01_orig_15.jpg', 'conv' => ... }, ...];
    # a frame that could not be extracted is nil.
    def capture_pair(original, converted, duration:, images_dir:, number:)
      return [] unless duration && duration.positive?

      PERCENTS.map do |pct|
        seconds = duration * pct / 100.0
        {
          'pct' => pct,
          'orig' => grab(original, seconds, images_dir, format('%02d_orig_%02d.jpg', number, pct)),
          'conv' => grab(converted, seconds, images_dir, format('%02d_conv_%02d.jpg', number, pct))
        }
      end
    end

    def grab(path, seconds, images_dir, name)
      target = File.join(images_dir, name)
      cmd = [Tools.require!(:ffmpeg), '-v', 'error', '-y', '-ss', format('%.3f', seconds), '-i', path,
             '-frames:v', '1', '-vf', "scale='min(#{MAX_WIDTH},iw*sar)':-2", '-q:v', '3', target]
      _out, _err, status = Open3.capture3(*cmd)
      status.success? && File.exist?(target) ? "images/#{name}" : nil
    end
  end
end
