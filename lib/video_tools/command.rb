require 'open3'

module VideoTools
  module Command
    module_function

    # Runs an argv-form command and returns its exit status (Integer).
    # With no prefix the child inherits the terminal, so HandBrake's live
    # progress line works. With a prefix, output is captured and re-printed
    # line by line under that indent.
    def run(cmd, prefix: nil, out: $stdout)
      if prefix.nil?
        system(*cmd)
        return $?.exitstatus || 1
      end

      status = nil
      Open3.popen2e(*cmd) do |stdin, output, wait_thread|
        stdin.close
        output.each_line { |line| out.puts("#{prefix}#{line.chomp}") }
        status = wait_thread.value.exitstatus
      end
      status || 1
    end
  end
end
