require 'fileutils'
require 'json'
require 'time'

module VideoTools
  # Everything a video-batch run has done, saved to <run dir>/run.json after
  # every step (and the HTML report re-rendered with it), so a crash loses
  # nothing and the next run can pick the journal up again.
  class RunJournal
    FILE = 'run.json'.freeze
    # Phases after which an item needs nothing more from a resumed run.
    SETTLED_PHASES = %w[done].freeze

    attr_reader :dir, :data

    # The newest run that never reached finish! (i.e. crashed or was killed).
    def self.unfinished(reports_dir)
      Dir.glob(File.join(reports_dir, '*', FILE)).sort.reverse_each do |path|
        data = JSON.parse(File.read(path))
        return new(File.dirname(path), data) if data['finished_at'].nil?
      rescue JSON::ParserError
        next
      end
      nil
    end

    def self.create(reports_dir, now = Time.now)
      base = now.strftime('%Y%m%d-%H%M')
      name = base
      suffix = 1
      name = "#{base}-#{suffix += 1}" while File.exist?(File.join(reports_dir, name))
      dir = File.join(reports_dir, name)
      FileUtils.mkdir_p(File.join(dir, 'images'))
      journal = new(dir, 'version' => 1, 'started_at' => now.iso8601, 'finished_at' => nil,
                         'resumed_at' => [], 'items' => [])
      journal.save
      journal
    end

    def initialize(dir, data)
      @dir = dir
      @data = data
    end

    def images_dir
      File.join(@dir, 'images')
    end

    def index_path
      File.join(@dir, 'index.html')
    end

    def items
      @data['items']
    end

    def add_item(item)
      item['n'] = items.size + 1
      item['started_at'] ||= Time.now.iso8601
      items << item
      save
      item
    end

    def save
      AtomicFile.write(File.join(@dir, FILE), JSON.pretty_generate(@data))
      Report.write(self)
    end

    # Called when a crashed run is picked up again. Items that were mid-way are
    # marked interrupted; the caller finishes any that had already reached the
    # output folder.
    def resume!(now = Time.now)
      (@data['resumed_at'] ||= []) << now.iso8601
      save
    end

    def unsettled_items
      items.reject { |item| SETTLED_PHASES.include?(item['phase']) }
    end

    def finish!(now = Time.now)
      @data['finished_at'] = now.iso8601
      save
    end
  end
end
