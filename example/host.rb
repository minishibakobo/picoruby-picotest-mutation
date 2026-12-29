# The VM that finds the mutants and runs the tests: build/mutation-host/bin/picoruby.
MRuby::Build.new("mutation-host") do |conf|
  conf.toolchain :gcc

  conf.cc.defines << "PICORB_PLATFORM_POSIX"
  conf.cc.defines << "MRB_TICK_UNIT=4"
  conf.cc.defines << "MRB_TIMESLICE_TICK_COUNT=3"
  conf.cc.defines << "MRB_INT64"
  conf.cc.defines << "MRB_WORD_BOXING"
  conf.cc.defines << "MRB_UTF8_STRING"
  conf.cc.defines << "MRB_SYMBOL_MAX=0"
  conf.cc.defines << "MRB_ARY_LENGTH_MAX=0"
  # before any gem: mruby-compiler reads it when its own mrbgem.rake runs
  conf.cc.defines << "MRC_PRISM_SERIALIZATION"

  conf.picoruby(alloc_estalloc: false)

  conf.linker.libraries << "ssl"
  conf.linker.libraries << "crypto"

  conf.gembox "mruby-posix"
  conf.gembox "minimum"
  conf.gembox "core"
  conf.gembox "stdlib"
  conf.gem core: "picoruby-bin-picoruby"
  conf.gem core: "picoruby-picotest"
  conf.gem core: "picoruby-prism"
  # what the Ruby files of the prism gem use
  conf.gem core: "picoruby-strscan"
  %w[
    mruby-stringio mruby-bigint mruby-class-ext mruby-compar-ext mruby-range-ext
    mruby-symbol-ext mruby-struct mruby-set mruby-catch
  ].each { |name| conf.gem gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/#{name}" }

  conf.gem github: "bash0C7/picoruby-picotest-parallel", checksum_hash: "e97d993c6eeddac7a331f94a6a1be81803bca3a1"
  conf.gem gemdir: File.expand_path("..", __dir__)
end
