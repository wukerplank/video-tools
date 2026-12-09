require_relative 'test_helper'

class EncoderTest < Minitest::Test
  E = VideoTools::Encoder

  def test_rf_tiers_by_resolution
    assert_equal [24, 25], E.tiers(1920, 1080).map { |t| t[:rf] }
    assert_equal [26, 27], E.tiers(3840, 2160).map { |t| t[:rf] }
    assert_equal [26, 27], E.tiers(1920, 1200).map { |t| t[:rf] }
    assert_equal [false, true], E.tiers(1280, 720).map { |t| t[:denoise] }
  end

  def test_size_limit_is_110_percent
    assert E.size_ok?(1100, 1000)
    refute E.size_ok?(1101, 1000)
  end
end
