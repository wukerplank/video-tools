require_relative 'test_helper'

class SubtitlesTest < Minitest::Test
  S = VideoTools::Subtitles

  def test_language_from_release_style_names
    assert_equal ['eng', 'English'], S.parse_name('Movie.2020.1080p.BluRay.x264-GRP.en.srt').values_at(:language, :title)
    assert_equal ['ger', 'German'], S.parse_name('Subs/Movie.Deutsch.srt').values_at(:language, :title)
    assert_equal ['fre', 'French'], S.parse_name('Subs/3_French.srt').values_at(:language, :title)
    assert_equal ['spa', 'Spanish'], S.parse_name('movie.spa.srt').values_at(:language, :title)
  end

  def test_forced_and_sdh_flags
    forced = S.parse_name('Movie.2020.eng.forced.srt')
    assert_equal ['eng', 'English (Forced)', true], forced.values_at(:language, :title, :forced)
    assert_equal 'English (SDH)', S.parse_name('Movie.en.sdh.srt')[:title]
    assert_equal 'German (SDH)', S.parse_name('Movie.ger.hi.srt')[:title]
  end

  def test_short_codes_only_count_at_the_end
    # "it" inside a title must not make the track Italian
    assert_equal 'eng', S.parse_name('It.Follows.2014.en.srt')[:language]
  end

  def test_language_from_parent_folder
    assert_equal 'ger', S.parse_name('German/1.srt')[:language]
  end

  def test_unknown_names_fall_back_to_und_with_cleaned_title
    result = S.parse_name('Subs/Directors_Commentary.srt')
    assert_equal ['und', 'Directors Commentary'], result.values_at(:language, :title)
  end

  def test_to_utf8
    assert_equal 'Grüße', S.to_utf8("\xEF\xBB\xBFGrüße".b)
    assert_equal 'Grüße', S.to_utf8("Gr\xFC\xDFe".b)                       # Latin-1 / Windows-1252
    assert_equal '„Ärger“', S.to_utf8("\x84\xC4rger\x93".b)                # Windows-1252 quotes
    assert_equal 'Grüße', S.to_utf8("\xFF\xFE".b + 'Grüße'.encode('UTF-16LE').b)
  end

  FakeProbe = Struct.new(:subtitle_streams)

  def test_embedded_text_kept_and_bitmap_dropped
    streams = %w[subrip hdmv_pgs_subtitle ass dvd_subtitle mov_text].map do |codec|
      { 'codec_name' => codec, 'tags' => { 'language' => 'eng' } }
    end
    embedded = S.classify_embedded(FakeProbe.new(streams))
    assert_equal [1, 3, 5], embedded.select(&:keep).map(&:track)
    assert_equal ['dropped bitmap subtitle'] * 2, embedded.reject(&:keep).map(&:reason)

    args = S.handbrake_args(embedded, [])
    assert_equal '1,3,5', args[args.index('--subtitle') + 1]
    assert_includes args, '--subtitle-burned=none'
  end

  def test_no_text_tracks_means_subtitle_none
    embedded = S.classify_embedded(FakeProbe.new([{ 'codec_name' => 'hdmv_pgs_subtitle' }]))
    args = S.handbrake_args(embedded, [])
    assert_equal 'none', args[args.index('--subtitle') + 1]
  end
end
