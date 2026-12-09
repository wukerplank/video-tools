require 'fileutils'
require 'json'
require 'time'

module VideoTools
  # Writes JSON so a crash mid-write never leaves a truncated file behind.
  module AtomicFile
    module_function

    def write(path, content)
      FileUtils.mkdir_p(File.dirname(path))
      tmp = "#{path}.tmp-#{Process.pid}"
      File.write(tmp, content)
      File.rename(tmp, path)
    end
  end

  # Ledger of folder fingerprints that were skipped or failed, so later cron
  # runs don't redo or re-report them. A folder whose files change gets a new
  # fingerprint and is looked at again.
  class StateStore
    def initialize(path)
      @path = path
      @entries = load
    end

    def entry(fingerprint)
      @entries[fingerprint]
    end

    def record(fingerprint, status:, reason:, folder:)
      @entries[fingerprint] = {
        'status' => status, 'reason' => reason, 'folder' => folder, 'recorded_at' => Time.now.iso8601
      }
      AtomicFile.write(@path, JSON.pretty_generate('version' => 1, 'entries' => @entries))
    end

    private

    def load
      return {} unless File.exist?(@path)

      JSON.parse(File.read(@path)).fetch('entries', {})
    rescue JSON::ParserError
      backup = "#{@path}.corrupt-#{Time.now.strftime('%Y%m%d%H%M%S')}"
      File.rename(@path, backup)
      warn "State file #{@path} was unreadable; moved it to #{backup} and started fresh"
      {}
    end
  end
end
