require 'fileutils'

module VideoTools
  # Exclusive, non-blocking run lock. Keep the lock file on local disk:
  # flock over SMB is unreliable.
  module Lock
    module_function

    # Returns the open File (keep it open for the life of the run), or nil if
    # another process holds the lock.
    def acquire(path)
      FileUtils.mkdir_p(File.dirname(path))
      file = File.open(path, File::RDWR | File::CREAT, 0o644)
      unless file.flock(File::LOCK_EX | File::LOCK_NB)
        file.close
        return nil
      end

      file.truncate(0)
      file.write("#{Process.pid}\n")
      file.flush
      file
    end
  end

  # Refuses to run against an SMB share that isn't mounted: an empty
  # /Volumes/<share> directory would otherwise look like an empty input folder,
  # or swallow the output.
  module MountCheck
    class Error < StandardError; end

    module_function

    def verify!(path)
      path = File.expand_path(path)
      parts = path.split('/')
      if parts[1] == 'Volumes' && parts[2]
        root = File.join('/Volumes', parts[2])
        mounted = File.directory?(root) && File.stat(root).dev != File.stat('/Volumes').dev
        raise Error, "#{root} is not mounted" unless mounted
      end
      raise Error, "#{path} does not exist or is not a directory" unless File.directory?(path)

      path
    end
  end
end
