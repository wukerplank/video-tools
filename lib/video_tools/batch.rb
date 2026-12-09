require 'fileutils'
require 'set'
require 'shellwords'
require 'tmpdir'

module VideoTools
  # The video-batch run: lock, scan the NAS input folder, convert single-video
  # folders, QC, promote to the output folder, delete the source, report.
  class Batch
    STAGING_PREFIX = 'video-batch-'.freeze
    CONVERTED = %w[converted converted_denoised].freeze

    def initialize(config, dry_run: false, force: false, verbose: false, out: $stdout)
      @config = config
      @dry_run = dry_run
      @force = force
      @log = TimestampedOutput.new(out, verbose: verbose)
      @journal = nil
      @handled = {}
      @waiting = Set.new
      @stop_reason = nil
    end

    # Returns the process exit code.
    def run
      lock = Lock.acquire(@config.lock_file)
      unless lock
        @log.puts 'Another video-batch run holds the lock; exiting.'
        return 0
      end

      begin
        check_environment!
        @state = StateStore.new(@config.state_file)
        unless @dry_run
          cleanup_leftovers
          resume_unfinished_run
        end

        @log.debug "Scanning #{@config.input_dir}#{@dry_run ? ' (dry run)' : ''}"
        while (candidate = next_candidate)
          process(candidate)
          break if @stop_reason
        end
        finish
        @stop_reason ? 1 : 0
      rescue MountCheck::Error, Tools::Missing => e
        @log.puts "Error: #{e.message}"
        1
      ensure
        lock.close
      end
    end

    private

    def check_environment!
      MountCheck.verify!(@config.input_dir)
      MountCheck.verify!(@config.output_dir)
      %i[handbrake ffmpeg ffprobe].each { |tool| Tools.require!(tool) }
      raise Tools::Missing, "HandBrake presets not found at #{HandBrake::PRESETS_PATH}" unless File.exist?(HandBrake::PRESETS_PATH)
    end

    # We hold the lock, so any staging dir or partial copy is from a dead run.
    def cleanup_leftovers
      Dir.glob(File.join(Dir.tmpdir, "#{STAGING_PREFIX}*")).each do |dir|
        @log.puts "Removing staging folder from a previous run: #{dir}"
        FileUtils.rm_rf(dir)
      end
      SafeCopy.sweep_stale_partials(@config.output_dir, out: @log)
    end

    def resume_unfinished_run
      journal = RunJournal.unfinished(@config.reports_dir)
      return unless journal

      @log.puts "Resuming unfinished run #{File.basename(journal.dir)}"
      @journal = journal
      journal.unsettled_items.each do |item|
        if item['phase'] == 'promoted' || (item['phase'] == 'promoting' && promoted_copy_present?(item))
          @log.puts "  #{item['folder_name']} had already reached the output folder; finishing it"
          finish_conversion(item)
        else
          phase = item['phase']
          item['status'] = 'interrupted'
          item['phase'] = 'done'
          item['reason'] = "The run stopped during #{phase}. The source folder was left untouched, so it gets " \
                           'picked up again.'
        end
      end
      journal.resume!
    end

    def promoted_copy_present?(item)
      item['target'] && item['expected_size'] && File.exist?(item['target']) &&
        File.size(item['target']) == item['expected_size']
    end

    def journal
      @journal ||= RunJournal.create(@config.reports_dir)
    end

    # Rescans the input folder each time, so folders that finish downloading
    # during a multi-day run are picked up too.
    def next_candidate
      scanner = Scanner.new(@config.input_dir, min_age_minutes: @config.min_age_minutes)
      scanner.folders.each do |folder|
        next if @handled.key?(folder)

        candidate = scanner.inspect_folder(folder)
        case candidate.kind
        when :in_progress
          @log.debug "Waiting: #{candidate.name} (#{candidate.reason})" if @waiting.add?(folder)
          next
        when :no_video
          @handled[folder] = true
          @log.debug "Ignoring: #{candidate.name} (#{candidate.reason})"
          next
        end

        @handled[folder] = true
        entry = @state.entry(candidate.fingerprint)
        if entry && !@force
          @log.debug "Already #{entry['status']} (#{entry['reason']}): #{candidate.name}"
          next
        end
        return candidate
      end
      nil
    end

    def process(candidate)
      @current_item = nil
      if candidate.kind == :multiple_videos
        skip_multiple(candidate)
        return
      end

      main = candidate.main_video
      target = File.join(@config.output_dir, "#{File.basename(main.path, '.*')}.mp4")
      probe = Probe.new(main.path)

      if File.exist?(target)
        skip_existing(candidate, probe, target)
      elsif probe.dolby_vision?
        skip_dolby_vision(candidate, probe, target)
      else
        convert(candidate, probe, target)
      end
    rescue StandardError => e
      @log.puts "Error processing #{candidate.name}: #{e.class}: #{e.message}"
      @log.debug e.backtrace.first(8).join("\n")
      return if @dry_run

      item = @current_item || add_item(candidate, 'status' => 'failed')
      fail_item(item, candidate, "Unexpected error: #{e.message}")
    end

    def base_item(candidate, target = nil)
      {
        'folder' => candidate.folder,
        'folder_name' => candidate.name,
        'fingerprint' => candidate.fingerprint,
        'main_video' => candidate.main_video && candidate.main_video.rel,
        'target' => target,
        'phase' => 'working',
        'warnings' => []
      }
    end

    def add_item(candidate, fields, target = nil)
      @current_item = journal.add_item(base_item(candidate, target).merge(fields))
    end

    def settle(item)
      item['phase'] = 'done'
      item['finished_at'] = Time.now.iso8601
      journal.save
    end

    def skip_multiple(candidate)
      @log.puts "Skipping #{candidate.name}: #{candidate.reason}"
      return if @dry_run

      item = add_item(candidate,
                      'status' => 'skipped_multiple',
                      'reason' => "#{candidate.videos.size} videos in this folder. Only folders with a single " \
                                  'video (not counting samples) are converted.',
                      'videos' => candidate.videos.map { |v| { 'rel' => v.rel, 'size' => v.size } })
      settle(item)
      @state.record(candidate.fingerprint, status: 'skipped', reason: 'multiple videos', folder: candidate.folder)
    end

    def skip_existing(candidate, probe, target)
      @log.puts "Skipping #{candidate.name}: #{File.basename(target)} already exists in the output folder"
      return if @dry_run

      item = add_item(candidate, { 'status' => 'skipped_exists', 'source' => probe.summary }, target)
      item['reason'] = "#{File.basename(target)} already exists in the output folder. Nothing was encoded; " \
                       'the source folder and the existing file were both left untouched.'
      begin
        item['output'] = Probe.new(target).summary
      rescue Probe::Error => e
        item['warnings'] << "Could not read the existing output: #{e.message}"
      end
      journal.save
      item['screenshots'] = Screenshots.capture_pair(candidate.main_video.path, target, duration: probe.duration,
                                                     images_dir: journal.images_dir, number: item['n'])
      settle(item)
      @state.record(candidate.fingerprint, status: 'skipped', reason: 'output already exists', folder: candidate.folder)
    end

    def skip_dolby_vision(candidate, probe, target)
      @log.puts "Skipping #{candidate.name}: Dolby Vision source (known gap)"
      return if @dry_run

      item = add_item(candidate, { 'status' => 'skipped_dolby_vision', 'source' => probe.summary }, target)
      settle(item)
      @state.record(candidate.fingerprint, status: 'skipped', reason: 'dolby vision', folder: candidate.folder)
    end

    def convert(candidate, probe, target)
      main = candidate.main_video
      embedded = Subtitles.classify_embedded(probe)
      externals = Subtitles.discover(candidate.subtitles)
      return print_plan(candidate, probe, target, embedded, externals) if @dry_run

      @log.puts "Converting #{candidate.name} (#{probe.width}x#{probe.height} #{probe.video_codec}, " \
                "#{format('%.2f GB', main.size.to_f / 1024**3)})"
      item = add_item(candidate, { 'status' => 'converting', 'phase' => 'encoding', 'source' => probe.summary }, target)

      Dir.mktmpdir(STAGING_PREFIX) do |staging|
        Subtitles.stage(externals, staging)
        item['subtitles'] = { 'embedded' => embedded.map(&:to_h_for_report),
                              'external' => externals.map(&:to_h_for_report) }
        journal.save

        encoder = Encoder.new(source: main.path, width: probe.width, height: probe.height, original_size: main.size,
                              subtitle_args: Subtitles.handbrake_args(embedded, externals),
                              staging_dir: staging, log: @log)
        result = encoder.run
        item['passes'] = result.passes.map(&:to_h_for_report)
        journal.save
        unless result.accepted
          last = result.passes.last
          reason = if last.status == :failed then "Encoding failed: #{last.reason}"
                   else "Both passes came out over #{(Encoder::SIZE_LIMIT * 100).round}% of the original size."
                   end
          return fail_item(item, candidate, reason)
        end

        staged = result.accepted.output
        item['phase'] = 'validating'
        journal.save
        expected_subtitles = embedded.count(&:keep) + externals.count(&:staged)
        problems = Validator.check(staged, source: probe, expected_subtitles: expected_subtitles)
        item['output'] = Probe.new(staged).summary.merge('path' => target) if problems.none? { |p| p.include?('ffprobe') }
        return fail_item(item, candidate, "Quality control failed: #{problems.join('; ')}") unless problems.empty?

        item['screenshots'] = Screenshots.capture_pair(main.path, staged, duration: probe.duration,
                                                       images_dir: journal.images_dir, number: item['n'])
        item['phase'] = 'promoting'
        item['expected_size'] = File.size(staged)
        item['denoised'] = result.denoised? ? true : false
        journal.save

        if File.exist?(target)
          return fail_item(item, candidate, "#{File.basename(target)} appeared in the output folder while encoding; " \
                                            'left both files alone.')
        end
        unless SafeCopy.promote(staged, target, delete_original: nil, out: @log)
          return fail_item(item, candidate, 'Could not copy the result into the output folder.')
        end

        item['phase'] = 'promoted'
        journal.save
        finish_conversion(item)
      end
    end

    def finish_conversion(item)
      folder = item['folder']
      FileUtils.rm_rf(folder)
      item['warnings'] << "Could not fully delete the source folder #{folder}; please remove it by hand." if File.exist?(folder)
      item['status'] = item['denoised'] ? 'converted_denoised' : 'converted'
      settle(item)
      @log.puts "Converted #{item['folder_name']} -> #{item['target']}"
    end

    def fail_item(item, candidate, reason)
      if (problem = mount_problem)
        @stop_reason = problem
        item['status'] = 'interrupted'
        item['reason'] = "#{problem}. Stopped the run; the source folder was left untouched."
        settle(item)
        @log.puts "Stopping: #{problem}"
        return
      end

      item['status'] = 'failed'
      item['reason'] = reason
      settle(item)
      @state.record(candidate.fingerprint, status: 'failed', reason: reason, folder: candidate.folder)
      @log.puts "Failed #{candidate.name}: #{reason}"
    end

    def mount_problem
      MountCheck.verify!(@config.input_dir)
      MountCheck.verify!(@config.output_dir)
      nil
    rescue MountCheck::Error => e
      e.message
    end

    def print_plan(candidate, probe, target, embedded, externals)
      staging = '<staging>'
      Subtitles.stage(externals, staging, dry_run: true)
      encoder = Encoder.new(source: candidate.main_video.path, width: probe.width, height: probe.height,
                            original_size: candidate.main_video.size,
                            subtitle_args: Subtitles.handbrake_args(embedded, externals),
                            staging_dir: staging, log: @log)
      tiers = Encoder.tiers(probe.width, probe.height)
      lines = ["Would convert #{candidate.name}",
               "  source: #{candidate.main_video.rel} (#{probe.width}x#{probe.height} #{probe.video_codec}, " \
               "#{probe.hdr}, #{candidate.main_video.size} bytes)",
               "  target: #{target}",
               "  RF #{tiers[0][:rf]}, retry with RF #{tiers[1][:rf]} + nlmeans if over " \
               "#{Encoder.size_limit(candidate.main_video.size)} bytes"]
      lines << "  samples ignored: #{candidate.samples.map(&:rel).join(', ')}" unless candidate.samples.empty?
      embedded.each do |s|
        lines << "  embedded subtitle ##{s.track} #{s.codec} #{s.language}#{s.title ? " \"#{s.title}\"" : ''}: " \
                 "#{s.keep ? 'keep' : s.reason}"
      end
      externals.each do |s|
        lines << "  external subtitle #{s.rel}: #{s.language} \"#{s.title}\""
      end
      lines << "  then delete #{candidate.folder}"
      lines << "  pass 1: #{Shellwords.join(encoder.first_command)}"
      @log.puts lines.join("\n")
    end

    def finish
      if @dry_run
        @log.puts 'Dry run: nothing was encoded, moved, deleted or recorded.'
        return
      end
      return @log.debug('Nothing to do.') unless @journal

      @journal.finish!
      @log.puts "Report: #{@journal.index_path}"
      return unless @config.open_report? && File.executable?('/usr/bin/open')

      system('/usr/bin/open', '-a', 'Safari', @journal.index_path)
    end
  end
end
