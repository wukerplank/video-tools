require 'open3'

module VideoTools
  # Subtitle handling for video-batch. Guarantee: text subtitles become soft
  # MP4 tracks, image-based ones are dropped, nothing is ever burned in.
  module Subtitles
    TEXT_CODECS = %w[subrip srt ass ssa webvtt mov_text text tx3g].freeze

    # [display name, ISO 639-2/B code (what HandBrake's docs use), aliases]
    LANGUAGES = [
      ['English', 'eng', %w[en eng english]],
      ['German', 'ger', %w[de deu ger german deutsch]],
      ['French', 'fre', %w[fr fra fre french francais français]],
      ['Spanish', 'spa', %w[es spa spanish espanol español castellano]],
      ['Italian', 'ita', %w[it ita italian italiano]],
      ['Dutch', 'dut', %w[nl nld dut dutch nederlands flemish]],
      ['Portuguese', 'por', %w[pt por portuguese portugues português]],
      ['Japanese', 'jpn', %w[ja jpn japanese]],
      ['Chinese', 'chi', %w[zh zho chi chinese mandarin cantonese]],
      ['Korean', 'kor', %w[ko kor korean]],
      ['Russian', 'rus', %w[ru rus russian]],
      ['Ukrainian', 'ukr', %w[uk ukr ukrainian]],
      ['Polish', 'pol', %w[pl pol polish polski]],
      ['Czech', 'cze', %w[cs ces cze czech cesky]],
      ['Slovak', 'slo', %w[sk slk slo slovak]],
      ['Hungarian', 'hun', %w[hu hun hungarian magyar]],
      ['Romanian', 'rum', %w[ro ron rum romanian]],
      ['Croatian', 'hrv', %w[hr hrv croatian]],
      ['Serbian', 'srp', %w[sr srp serbian]],
      ['Slovenian', 'slv', %w[sl slv slovenian slovene]],
      ['Bulgarian', 'bul', %w[bg bul bulgarian]],
      ['Greek', 'gre', %w[el ell gre greek]],
      ['Turkish', 'tur', %w[tr tur turkish]],
      ['Swedish', 'swe', %w[sv swe swedish svenska]],
      ['Norwegian', 'nor', %w[no nor nob nno norwegian norsk]],
      ['Danish', 'dan', %w[da dan danish dansk]],
      ['Finnish', 'fin', %w[fi fin finnish suomi]],
      ['Icelandic', 'ice', %w[is isl ice icelandic]],
      ['Estonian', 'est', %w[et est estonian]],
      ['Latvian', 'lav', %w[lv lav latvian]],
      ['Lithuanian', 'lit', %w[lt lit lithuanian]],
      ['Catalan', 'cat', %w[ca cat catalan]],
      ['Arabic', 'ara', %w[ar ara arabic]],
      ['Hebrew', 'heb', %w[he heb hebrew]],
      ['Persian', 'per', %w[fa fas per persian farsi]],
      ['Hindi', 'hin', %w[hin hindi]], # "hi" means hearing impaired in subtitle names
      ['Thai', 'tha', %w[th tha thai]],
      ['Vietnamese', 'vie', %w[vi vie vietnamese]],
      ['Indonesian', 'ind', %w[id ind indonesian]],
      ['Malay', 'may', %w[ms msa may malay]]
    ].freeze

    ALIASES = LANGUAGES.each_with_object({}) do |(name, code, aliases), map|
      aliases.each { |a| map[a] = [name, code] }
    end.freeze
    CODE_NAMES = LANGUAGES.each_with_object({}) do |(name, code, aliases), map|
      ([code] + aliases.select { |a| a.length == 3 }).each { |c| map[c] = name }
    end.freeze

    FORCED_WORDS = %w[forced foreign].freeze
    SDH_WORDS = %w[sdh cc hi hearing hoh impaired].freeze
    GENERIC_FOLDERS = %w[subs sub subtitles subtitle untertitel].freeze

    Embedded = Struct.new(:track, :codec, :language, :title, :forced, :keep, :reason, keyword_init: true) do
      def to_h_for_report
        { 'track' => track, 'codec' => codec, 'language' => language, 'title' => title,
          'forced' => forced, 'kept' => keep, 'reason' => reason }
      end
    end

    External = Struct.new(:source, :rel, :language, :language_name, :title, :forced, :sdh, :staged, :error,
                          keyword_init: true) do
      def to_h_for_report
        { 'file' => rel, 'language' => language, 'title' => title, 'forced' => forced, 'sdh' => sdh,
          'added' => !staged.nil?, 'reason' => error }
      end
    end

    module_function

    # One entry per embedded subtitle stream; track numbers are 1-based in
    # stream order, which is how HandBrake numbers them.
    def classify_embedded(probe)
      probe.subtitle_streams.each_with_index.map do |stream, index|
        codec = stream['codec_name'].to_s
        keep = TEXT_CODECS.include?(codec)
        Embedded.new(track: index + 1, codec: codec, language: Probe.language(stream),
                     title: Probe.title(stream), forced: stream.dig('disposition', 'forced').to_i == 1,
                     keep: keep, reason: keep ? nil : 'dropped bitmap subtitle')
      end
    end

    # Guesses language and track title from a sidecar's path relative to the
    # source folder, e.g. "Subs/Movie.2020.de.forced.srt".
    def parse_name(rel)
      stem = File.basename(rel, '.*')
      tokens = tokenize(stem)
      forced = (tokens & FORCED_WORDS).any?
      sdh = (tokens & SDH_WORDS).any?

      match = language_from_tokens(tokens)
      parent = File.basename(File.dirname(rel))
      if match.nil? && parent != '.' && !GENERIC_FOLDERS.include?(parent.downcase)
        match = language_from_tokens(tokenize(parent))
      end

      if match
        name, code = match
        suffix = if forced then ' (Forced)'
                 elsif sdh then ' (SDH)'
                 else ''
                 end
        { language: code, language_name: name, title: "#{name}#{suffix}", forced: forced, sdh: sdh }
      else
        cleaned = stem.gsub(/[._]+/, ' ').strip
        { language: 'und', language_name: nil, title: cleaned.empty? ? 'Subtitle' : cleaned,
          forced: forced, sdh: sdh }
      end
    end

    def tokenize(text)
      text.downcase.split(/[^[:alnum:]]+/).reject(&:empty?)
    end

    # Full language names count anywhere; short codes only near the end of the
    # name, where release naming puts them (avoids "it" in a title meaning Italian).
    def language_from_tokens(tokens)
      candidates = tokens.reject { |t| t =~ /\A\d+\z/ || FORCED_WORDS.include?(t) || SDH_WORDS.include?(t) }
      candidates.reverse_each do |token|
        match = ALIASES[token]
        return match if match && token.length >= 4
      end
      candidates.last(2).reverse_each do |token|
        match = ALIASES[token]
        return match if match
      end
      nil
    end

    def language_name(code)
      CODE_NAMES[code.to_s.downcase]
    end

    def discover(files)
      files.map do |file|
        External.new(source: file.path, rel: file.rel, **parse_name(file.rel))
      end
    end

    # Decodes subtitle bytes to UTF-8: UTF-8 (with or without BOM), UTF-16 with
    # BOM, otherwise Windows-1252, falling back to ISO-8859-1.
    def to_utf8(bytes)
      raw = bytes.dup.force_encoding(Encoding::BINARY)
      if raw.start_with?("\xEF\xBB\xBF".b)
        raw = raw.byteslice(3..-1)
      elsif raw.start_with?("\xFF\xFE".b)
        return raw.byteslice(2..-1).force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      elsif raw.start_with?("\xFE\xFF".b)
        return raw.byteslice(2..-1).force_encoding(Encoding::UTF_16BE).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      end

      utf8 = raw.dup.force_encoding(Encoding::UTF_8)
      return utf8 if utf8.valid_encoding?

      begin
        raw.dup.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8)
      rescue Encoding::UndefinedConversionError
        raw.dup.force_encoding(Encoding::ISO_8859_1).encode(Encoding::UTF_8)
      end
    end

    # Writes each sidecar into the staging dir as clean UTF-8 SRT named
    # sub_01.srt, sub_02.srt, ... (no commas: HandBrake splits its lists on them).
    # With dry_run, only the planned file names are filled in.
    def stage(externals, dir, dry_run: false)
      externals.each_with_index do |sub, index|
        base = format('sub_%02d', index + 1)
        srt = File.join(dir, "#{base}.srt")
        if dry_run
          sub.staged = srt
          next
        end

        ext = File.extname(sub.source).downcase
        text = to_utf8(File.binread(sub.source))
        if ext == '.srt'
          File.write(srt, text)
        else
          input = File.join(dir, "#{base}#{ext}")
          File.write(input, text)
          _out, err, status = Open3.capture3(Tools.require!(:ffmpeg), '-v', 'error', '-y', '-i', input, '-c:s', 'srt', srt)
          unless status.success?
            sub.error = "could not convert to SRT: #{err.strip.lines.last.to_s.strip}"
            next
          end
        end

        if File.read(srt, encoding: 'UTF-8').include?('-->')
          sub.staged = srt
        else
          sub.error = 'empty or unreadable subtitle file'
        end
      rescue StandardError => e
        sub.error = "could not read: #{e.message}"
      end
    end

    def handbrake_args(embedded, externals)
      kept = embedded.select(&:keep)
      staged = externals.select(&:staged)

      args = ['--subtitle', kept.empty? ? 'none' : kept.map(&:track).join(','), '--subtitle-burned=none']
      unless staged.empty?
        args += ['--srt-file', staged.map(&:staged).join(','),
                 '--srt-codeset', (['UTF-8'] * staged.size).join(','),
                 '--srt-lang', staged.map(&:language).join(',')]
      end

      # --subname names output tracks in order: kept embedded first, then SRTs.
      names = kept.map { |s| s.title || language_name(s.language) || s.language } + staged.map(&:title)
      args += ['--subname', names.map { |n| n.to_s.tr(',', ' ').strip }.join(',')] unless names.empty?
      args
    end
  end
end
