# The host build of PicoRuby with this gem: build/host/bin/picoruby.
load "#{MRUBY_ROOT}/build_config/default.rb"

conf = MRuby.targets["host"]
conf.gem github: "minishibakobo/picoruby-picotest-parallel", checksum_hash: "e97d993c6eeddac7a331f94a6a1be81803bca3a1"
# this checkout. In your project: github: and checksum_hash:, as in README.md
conf.gem gemdir: File.expand_path("..", __dir__)
