# A 32-bit ARM VM that runs the tests under qemu-arm: build/mutation-arm/bin/picoruby.
# It needs neither this gem nor Prism. The Integer width and the boxing are those of the 32-bit boards.
MRuby::CrossBuild.new("mutation-arm") do |conf|
  conf.toolchain :gcc
  conf.ports :posix

  conf.cc.command = "arm-linux-gnueabihf-gcc"
  conf.cxx.command = "arm-linux-gnueabihf-g++"
  conf.linker.command = "arm-linux-gnueabihf-gcc"
  conf.archiver.command = "arm-linux-gnueabihf-ar"
  # no ARM libc is looked up when it runs
  conf.linker.flags << "-static"

  conf.cc.defines << "PICORB_PLATFORM_POSIX"
  conf.cc.defines << "MRB_TICK_UNIT=4"
  conf.cc.defines << "MRB_TIMESLICE_TICK_COUNT=3"
  conf.cc.defines << "MRB_INT32"
  conf.cc.defines << "MRB_WORD_BOXING"
  conf.cc.defines << "MRB_32BIT"
  conf.cc.defines << "MRB_UTF8_STRING"
  conf.cc.defines << "_TIME_BITS=64"
  conf.cc.defines << "_FILE_OFFSET_BITS=64"

  conf.picoruby(alloc_align: 4)

  conf.gem gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-bigint"
  conf.gembox "mruby-posix"
  conf.gembox "minimum"
  conf.gembox "core"
  conf.gembox "stdlib"
  conf.gem core: "picoruby-bin-picoruby"
  conf.gem core: "picoruby-picotest"
end
