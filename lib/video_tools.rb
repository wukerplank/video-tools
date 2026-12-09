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
