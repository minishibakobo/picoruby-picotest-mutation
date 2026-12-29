require "picotest"
require "picotest-parallel"

exit Picotest::Runner.new("example/test", load_files: ["example/heater.rb"]).run_parallel(jobs: 4)
