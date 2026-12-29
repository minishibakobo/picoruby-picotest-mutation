require "picotest"
require "picotest-parallel"
require "picotest-mutation"

source = "example/heater.rb"
mutants = Picotest::Mutants.find(File.read(source))
runner = Picotest::Runner.new("example/test", load_files: [source])
result = runner.run_mutations(source, mutants, jobs: (ENV["JOBS"] || 4).to_i, timeout: (ENV["TIMEOUT"] || 5).to_f)
exit result[:survived].empty? ? 0 : 1
