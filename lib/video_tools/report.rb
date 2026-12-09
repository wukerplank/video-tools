require 'erb'
require 'time'

module VideoTools
  # Renders a run journal to a self-contained index.html (inline CSS/JS).
  module Report
    TEMPLATE = File.join(TEMPLATE_DIR, 'report.html.erb')

    STATUSES = {
      'converted' => ['Converted', 'ok'],
      'converted_denoised' => ['Converted (Denoised)', 'ok2'],
      'skipped_exists' => ['Skipped — Output Already Exists', 'warn'],
      'skipped_multiple' => ['Skipped — Multiple Videos', 'muted'],
      'skipped_dolby_vision' => ['Skipped — Dolby Vision (known gap)', 'gap'],
      'failed' => ['Failed', 'bad'],
      'interrupted' => ['Interrupted', 'warn'],
      'converting' => ['In progress', 'busy']
    }.freeze

    module_function

    def write(journal)
      html = ERB.new(File.read(TEMPLATE, encoding: 'UTF-8'), trim_mode: '-').result(Context.new(journal).get_binding)
      AtomicFile.write(journal.index_path, html)
    end

    # Methods available inside the template.
    class Context
      include ERB::Util

      attr_reader :journal, :data, :items

      def initialize(journal)
        @journal = journal
        @data = journal.data
        @items = journal.items
      end

      def get_binding
        binding
      end

      def status_label(status)
        (STATUSES[status] || [status.to_s, 'muted'])[0]
      end

      def status_class(status)
        (STATUSES[status] || [status.to_s, 'muted'])[1]
      end

      def counts
        items.group_by { |i| i['status'] }.map { |status, list| [status, list.size] }
             .sort_by { |status, _| STATUSES.keys.index(status) || 99 }
      end

      def converted_items
        items.select { |i| %w[converted converted_denoised].include?(i['status']) }
      end

      def time(value)
        value ? Time.parse(value).strftime('%Y-%m-%d %H:%M') : '—'
      end

      def elapsed
        started = Time.parse(data['started_at'])
        ended = data['finished_at'] ? Time.parse(data['finished_at']) : Time.now
        duration(ended - started)
      end

      def duration(seconds)
        return '—' if seconds.nil?

        seconds = seconds.to_f.round
        format('%d:%02d:%02d', seconds / 3600, (seconds % 3600) / 60, seconds % 60)
      end

      def size(bytes)
        return '—' if bytes.nil?

        bytes = bytes.to_f
        if bytes >= 1024**3 then format('%.2f GB', bytes / 1024**3)
        elsif bytes >= 1024**2 then format('%.1f MB', bytes / 1024**2)
        else format('%.0f KB', bytes / 1024)
        end
      end

      def rate(bits)
        bits ? format('%.1f Mbit/s', bits.to_f / 1_000_000) : '—'
      end

      def percent_change(from, to)
        return '' unless from && to && from.to_f.positive?

        format('%+.1f%%', (to.to_f - from) * 100 / from)
      end

      def resolution(media)
        v = media && media['video']
        v && v['width'] ? "#{v['width']}×#{v['height']}" : '—'
      end

      def video_codec(media)
        v = media && media['video']
        return '—' unless v

        [v['codec'], v['profile']].compact.join(' ')
      end

      def audio_list(media)
        return '—' unless media

        tracks = media['audio'] || []
        return 'none' if tracks.empty?

        tracks.map { |a| [a['language'], a['codec'], a['layout'] || (a['channels'] && "#{a['channels']}ch")].compact.join(' ') }
              .join(', ')
      end

      def subtitle_list(media)
        return '—' unless media

        tracks = media['subtitles'] || []
        return 'none' if tracks.empty?

        tracks.map { |s| [s['language'], s['title'] && "“#{s['title']}”", s['codec']].compact.join(' ') }.join(', ')
      end

      def other_label(item)
        item['status'] == 'skipped_exists' ? 'Existing output' : 'Output'
      end

      def output_name(item)
        item['target'] ? File.basename(item['target']) : nil
      end
    end
  end
end
