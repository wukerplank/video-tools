require 'open3'
require 'shellwords'

module VideoTools
  # HandBrake encoding for video-batch: x265 10-bit, resolution-aware RF, and a
  # denoised retry when the first pass comes out too big.
  class Encoder
    SIZE_LIMIT = 1.10
    POLL_SECONDS = 10
    KILL_GRACE_SECONDS = 30

    Pass = Struct.new(:number, :rf, :denoise, :output, :log, :status, :size, :seconds, :reason,
                      keyword_init: true) do
      def to_h_for_report
        { 'number' => number, 'rf' => rf, 'denoise' => denoise, 'status' => status.to_s, 'size' => size,
          'seconds' => seconds, 'reason' => reason }
      end
    end

    Result = Struct.new(:passes, :accepted, keyword_init: true) do
      def denoised?
        accepted && accepted.denoise
      end
    end

    # Pass 1 and the retry for a source resolution.
    def self.tiers(width, height)
      if width <= 1920 && height <= 1080
        [{ rf: 24, denoise: false }, { rf: 25, denoise: true }]
      else
        [{ rf: 26, denoise: false }, { rf: 27, denoise: true }]
      end
    end

    def self.size_limit(original_size)
      (original_size * SIZE_LIMIT).floor
    end

    def self.size_ok?(size, original_size)
      size <= size_limit(original_size)
    end

    def initialize(source:, width:, height:, original_size:, subtitle_args:, staging_dir:, log:)
      @source = source
      @tiers = self.class.tiers(width, height)
      @limit = self.class.size_limit(original_size)
      @subtitle_args = subtitle_args
      @staging_dir = staging_dir
      @log = log
    end

    def command(tier, output)
      cmd = [Tools.require!(:handbrake), *HandBrake.preset_args,
             '-i', @source, '-o', output,
             '-f', 'av_mp4', '--optimize',
             '-e', 'x265_10bit', '--encoder-preset', 'medium', '--encoder-profile', 'main10',
             '-q', tier[:rf].to_s]
      cmd += ['--nlmeans=medium', '--nlmeans-tune', 'film'] if tier[:denoise]
      cmd + @subtitle_args
    end

    def first_command
      command(@tiers.first, File.join(@staging_dir, 'pass1.mp4'))
    end

    # Runs pass 1, and pass 2 only if pass 1 is over the size limit.
    # Returns a Result; accepted is nil when no pass produced a usable file.
    def run
      passes = []
      @tiers.each_with_index do |tier, index|
        pass = encode(index + 1, tier)
        passes << pass
        return Result.new(passes: passes, accepted: pass) if pass.status == :ok
        return Result.new(passes: passes, accepted: nil) if pass.status == :failed
      end
      Result.new(passes: passes, accepted: nil)
    end

    private

    def encode(number, tier)
      output = File.join(@staging_dir, "pass#{number}.mp4")
      log_path = File.join(@staging_dir, "pass#{number}.log")
      pass = Pass.new(number: number, rf: tier[:rf], denoise: tier[:denoise], output: output, log: log_path)
      label = "pass #{number} (RF #{tier[:rf]}#{tier[:denoise] ? ', nlmeans medium/film' : ''})"
      @log.puts "  Encoding #{label}"
      @log.debug "  #{Shellwords.join(command(tier, output))}"

      started = Time.now
      exit_status, aborted = run_handbrake(command(tier, output), output, log_path, label)
      pass.seconds = (Time.now - started).round
      pass.size = File.exist?(output) ? File.size(output) : nil

      if aborted
        pass.status = :over_limit
        pass.reason = "stopped early: output passed #{(SIZE_LIMIT * 100).round}% of the original size"
      elsif exit_status != 0 || pass.size.nil?
        pass.status = :failed
        pass.reason = "HandBrakeCLI exited with status #{exit_status}: #{log_tail(log_path)}"
      elsif pass.size > @limit
        pass.status = :over_limit
        pass.reason = "output is #{pass.size} bytes, over the #{@limit}-byte limit"
      else
        pass.status = :ok
      end
      @log.puts "  #{label}: #{pass.status} after #{pass.seconds}s#{pass.reason ? " (#{pass.reason})" : ''}"
      pass
    end

    # Streams HandBrake's output to a log file, logs progress every 10%, and
    # stops the encode as soon as the output grows past the size limit (the
    # final file is only ever bigger than the partial one).
    def run_handbrake(cmd, output, log_path, label)
      aborted = false
      killed_at = nil
      last_step = -1

      status = Open3.popen2e(*cmd) do |stdin, io, wait_thread|
        stdin.close
        File.open(log_path, 'w') do |log_file|
          loop do
            if IO.select([io], nil, nil, POLL_SECONDS)
              chunk = io.read_nonblock(65_536, exception: false)
              break if chunk.nil?

              unless chunk == :wait_readable
                log_file.write(chunk)
                last_step = report_progress(chunk, label, last_step)
              end
            end

            if killed_at.nil? && File.exist?(output) && File.size(output) > @limit
              aborted = true
              killed_at = Time.now
              signal(wait_thread.pid, 'TERM')
            elsif killed_at && Time.now - killed_at > KILL_GRACE_SECONDS
              signal(wait_thread.pid, 'KILL')
            end
          end
        end
        wait_thread.value
      end

      [status.exitstatus || 1, aborted]
    end

    def report_progress(chunk, label, last_step)
      match = chunk.scan(/Encoding: task \d+ of \d+, ([\d.]+) %(?:.*?ETA ([\dhms]+))?/).last
      return last_step unless match

      step = (match[0].to_f / 10).floor
      return last_step if step <= last_step || step >= 10

      eta = match[1] ? ", ETA #{match[1]}" : ''
      @log.puts "    #{label}: #{step * 10}%#{eta}"
      step
    end

    def signal(pid, name)
      Process.kill(name, pid)
    rescue Errno::ESRCH
      nil
    end

    def log_tail(path, lines = 5)
      return '' unless File.exist?(path)

      File.read(path, encoding: 'BINARY').force_encoding('UTF-8').scrub
          .split(/[\r\n]+/).reject { |l| l.start_with?('Encoding: task') }.last(lines).join(' | ')
    end
  end
end
