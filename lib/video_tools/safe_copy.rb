require 'fileutils'
require 'pathname'

module VideoTools
  # Moves a locally-written file onto a possibly flaky network mount (AFP/SMB,
  # whose flush/close can fail with EINVAL) without ever leaving a half-written
  # target behind.
  #
  # Strategy: copy into a hidden sibling ".<name>.partial-<pid>" on the
  # destination, verify it landed intact, then promote it with a same-filesystem
  # rename (atomic, no data streaming). The original is only removed once a
  # verified copy exists. Any failure returns false and leaves the original as is.
  module SafeCopy
    MAX_ATTEMPTS = 3
    PARTIAL_GLOB = '.*.partial-*'.freeze

    module_function

    def staging_path_for(target_path)
      target_path = Pathname.new(target_path)
      target_path.dirname / ".#{target_path.basename}.partial-#{Process.pid}"
    end

    def promote(source_temp, target_path, delete_original:, out: $stdout, sleeper: ->(s) { sleep(s) })
      source_temp = Pathname.new(source_temp)
      target_path = Pathname.new(target_path)
      staging_path = staging_path_for(target_path)

      attempts = 0
      begin
        attempts += 1
        staging_path.delete if staging_path.exist?
        FileUtils.cp(source_temp.to_s, staging_path.to_s)

        raise 'staged copy did not land intact on destination' unless staged_file_ok?(staging_path, source_temp, out: out)
      rescue StandardError => e
        if attempts < MAX_ATTEMPTS
          out.puts "    Destination write attempt #{attempts} failed (#{e.message}) - retrying..."
          sleeper.call(2**attempts)
          retry
        end
        out.puts "  Destination write failed after #{attempts} attempts (#{e.message}) - original left untouched, skipping"
        staging_path.delete if staging_path.exist?
        return false
      end

      # Same-filesystem rename: atomic, and the only step that touches the target.
      File.rename(staging_path.to_s, target_path.to_s)
      if delete_original
        delete_original = Pathname.new(delete_original)
        delete_original.delete if delete_original.exist? && delete_original != target_path
      end
      true
    rescue StandardError => e
      out.puts "  Promotion failed (#{e.message}) - original left untouched, skipping"
      staging_path.delete if staging_path && staging_path.exist?
      false
    end

    # Exact size match with the source, plus a metadata read-back so a
    # truncated/corrupt flush is caught before it replaces anything.
    def staged_file_ok?(staging_path, source_temp, out: $stdout)
      return false unless staging_path.exist?

      if staging_path.size != source_temp.size
        out.puts "    Staged file size mismatch (#{source_temp.size} -> #{staging_path.size} bytes)"
        return false
      end

      duration = Probe.new(staging_path).duration
      if duration.nil? || duration <= 0
        out.puts '    Staged file is not a readable video'
        return false
      end

      true
    rescue StandardError => e
      out.puts "    Staged-file verification error: #{e.message}"
      false
    end

    # Leftover partial files from a crashed run are never valid inputs and never
    # the original; remove them so reruns start clean.
    def sweep_stale_partials(directory, recursive: false, out: $stdout)
      pattern = recursive ? "**/#{PARTIAL_GLOB}" : PARTIAL_GLOB
      Pathname.new(directory).glob(pattern, File::FNM_DOTMATCH).each do |path|
        next unless path.file?

        out.puts "Removing stale partial from a previous run: #{path}"
        path.delete
      end
    rescue StandardError => e
      out.puts "Warning: could not sweep stale partials: #{e.message}"
    end
  end
end
