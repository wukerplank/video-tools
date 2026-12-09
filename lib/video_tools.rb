# Shared library behind tomp4, video-converter and video-batch.
# The executables in libexec/ only parse options and call into here.
module VideoTools
  ROOT = File.expand_path('..', __dir__)
  LIBEXEC_DIR = File.join(ROOT, 'libexec')
  TEMPLATE_DIR = File.join(__dir__, 'video_tools', 'templates')
end

require_relative 'video_tools/media'
require_relative 'video_tools/tools'
require_relative 'video_tools/log'
require_relative 'video_tools/command'
require_relative 'video_tools/probe'
require_relative 'video_tools/handbrake'
require_relative 'video_tools/safe_copy'
require_relative 'video_tools/tomp4'
require_relative 'video_tools/directory_converter'
require_relative 'video_tools/config'
require_relative 'video_tools/lock'
require_relative 'video_tools/state_store'
require_relative 'video_tools/scanner'
require_relative 'video_tools/subtitles'
require_relative 'video_tools/encoder'
require_relative 'video_tools/validator'
require_relative 'video_tools/screenshots'
require_relative 'video_tools/report'
require_relative 'video_tools/run_journal'
require_relative 'video_tools/batch'
