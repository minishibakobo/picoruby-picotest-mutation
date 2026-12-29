# The host build of PicoRuby with this gem: build/host/bin/picoruby.
load "#{MRUBY_ROOT}/build_config/default.rb"

conf = MRuby.targets["host"]
# this checkout. In your project: github: and checksum_hash:, as in README.md
conf.gem gemdir: File.expand_path("..", __dir__)
