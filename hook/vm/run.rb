# The part on the PicoRuby VM. Runs all tests and, when they pass, the mutants of the changed lines. The result goes to result.json.
require "json"
require "picotest"
require "picotest-parallel"
require "picotest-mutation"
# the prism gem that the build of PicoRuby puts beside bin/
$LOAD_PATH.concat Dir["#{RbConfig::CONFIG["prefix"]}/lib/picoruby/gems/gems/prism-*/lib"]

# How many mutants to run between two looks at the time
SLICE = 20
MARK = "@@ picotest-hook: errors @@"

job = JSON.parse(File.read(ARGV[0]))
vm = ENV["RUBY"]

# The line numbers are those of the script that picotest puts together. Turns them into those of the files
def original_lines(text, script)
  lines = File.read(script).split("\n")
  text.split("\n").map do |message|
    head = "#{script}:"
    next message unless message.start_with?(head)
    number, rest = message[head.size..].split(":", 2)
    index = number.to_i - 2
    index -= 1 while 0 <= index && !lines[index].to_s.start_with?("# >>> embedded from ")
    index < 0 ? message : "#{lines[index].sub("# >>> embedded from ", "")}:#{number.to_i - index - 1}:#{rest}"
  end.join("\n")
end

def finish(job, result)
  File.open("#{job["tmpdir"]}/result.json", "w") { |f| f.print JSON.generate(result) }
end

# A test file can name them while it loads, as in `class BrokenBus < FakeBus`.
# One that does not load is left to the tests: they say on which line.
job["load_files"].each do |path|
  load path
rescue StandardError, ScriptError
  nil
end

started = Time.now.to_f
ENV["RUBY"] = "sh #{job["limited"]} #{job["timeout"]} #{vm}"
tests = Picotest::Runner.new(job["test_dir"], tmpdir: job["tmpdir"], load_files: job["load_files"])
errors = tests.run_parallel(jobs: job["jobs"])
test_seconds = Time.now.to_f - started

if 0 < errors
  finish(job, { passed: false, test_seconds: test_seconds })
  puts MARK
  tests.print_errors
  # why a VM crashed is in its standard error only
  Dir.glob("#{job["tmpdir"]}/*_error").sort.each do |path|
    text = File.read(path)
    puts "#{File.basename(path, "_error")} wrote to its standard error:", original_lines(text, path.sub("_error", ".rb")) unless text.empty?
  end
else
  # run_mutations has a time limit of its own
  ENV["RUBY"] = vm
  mutations = job["targets"].map do |path, ranges|
    mutants = Picotest::Mutants.find(File.read(path)).select do |mutant|
      ranges.any? { |from, to| from <= mutant[:line] && mutant[:line] <= to }
    end
    result = { path: path, mutants: mutants.size, detected: 0, timed_out: 0, survived: [], untried: 0 }
    until mutants.empty?
      if job["budget"] < Time.now.to_f - started
        result[:untried] = mutants.size
        break
      end
      runner = Picotest::Runner.new(job["test_dir"], tmpdir: job["tmpdir"], load_files: job["load_files"])
      found = runner.run_mutations(path, mutants.shift(SLICE), jobs: job["jobs"], timeout: job["timeout"])
      result[:detected] += found[:detected].size
      result[:timed_out] += found[:timed_out].size
      result[:survived] += found[:survived]
    end
    source = File.read(path)
    result[:survived] = result[:survived].map do |mutant|
      # the position in the line, in bytes, tells the same change in one line apart
      column = mutant[:offset] - (source.byteslice(0, mutant[:offset]).rindex("\n") || -1) - 1
      mutant.merge(column: column)
    end
    result
  end
  finish(job, { passed: true, test_seconds: test_seconds, mutations: mutations })
end
