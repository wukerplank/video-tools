module VideoTools
  # IO-like wrappers so library code can just call `out.puts`.

  # Prefixes every line, e.g. to nest tomp4's messages under video-converter's.
  class IndentedOutput
    def initialize(io, prefix)
      @io = io
      @prefix = prefix
    end

    def puts(*messages)
      messages = [''] if messages.empty?
      messages.each do |message|
        message.to_s.split("\n", -1).each { |line| @io.puts("#{@prefix}#{line}") }
      end
      @io.flush
      nil
    end
  end

  # Timestamped log lines for unattended runs (cron mails or redirects stdout).
  class TimestampedOutput
    attr_reader :verbose

    def initialize(io = $stdout, verbose: false)
      @io = io
      @verbose = verbose
    end

    def puts(*messages)
      messages.each do |message|
        message.to_s.strip.split("\n").each do |line|
          @io.puts("[#{Time.now.strftime('%Y-%m-%d %H:%M:%S')}] #{line}")
        end
      end
      @io.flush
      nil
    end

    def debug(message)
      puts(message) if @verbose
    end
  end
end
