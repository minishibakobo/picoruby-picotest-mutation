# Runs the hook with the JSON that Claude Code gives it, on a copy of example/. For CRuby.
require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"

Encoding.default_external = Encoding::UTF_8

class HookTest < Minitest::Test
  parallelize_me!

  HOOK = File.expand_path("../exe/picotest-hook", __dir__)
  EXAMPLE = File.expand_path("../../example", __dir__)
  # the default is the VM of "Run the example" in the README
  VM = ENV["PICOTEST_HOOK_VM"] || File.expand_path("../../vendor/picoruby-4.1.0/build/host/bin/picoruby", __dir__)
  # A test of the limit itself. With it, no mutant of the line of hot? survives
  BOUNDARY = "    assert_true(@heater.hot?(40))\n"

  def setup
    @tmp = File.realpath(Dir.mktmpdir)
    @dir = "#{@tmp}/example"
    FileUtils.mkdir_p(["#{@dir}/test", "#{@tmp}/tmp"])
    %w[heater.rb test/heater_test.rb].each { |path| FileUtils.cp("#{EXAMPLE}/#{path}", "#{@dir}/#{path}") }
    git("init", "-q")
    commit
  end

  def teardown = FileUtils.rm_rf(@tmp)

  def git(*args) = system("git", "-C", @dir, *args, exception: true)

  def commit
    git("add", "-A")
    git("-c", "user.name=test", "-c", "user.email=test@example.invalid", "commit", "-q", "-m", "test")
  end

  def edit(path, from, to)
    source = File.read("#{@dir}/#{path}")
    assert_includes(source, from)
    File.write("#{@dir}/#{path}", source.sub(from) { to })
  end

  def hook_env
    { "PICOTEST_HOOK_VM" => VM, "PICOTEST_HOOK_STATE" => "#{@tmp}/state", "TMPDIR" => "#{@tmp}/tmp", "CLAUDE_PROJECT_DIR" => nil }
  end

  def start(tool: "Edit", path: "heater.rb", session: "s1", env: {})
    input = { session_id: session, cwd: @dir, hook_event_name: "PostToolUse", tool_name: tool,
              tool_input: tool == "Bash" ? { command: "sed" } : { file_path: "#{@dir}/#{path}" } }
    Thread.new do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      out, err, status = Open3.capture3(hook_env.merge(env), HOOK, stdin_data: JSON.generate(input))
      { out: out, err: err, status: status.exitstatus, seconds: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(2) }
    end
  end

  def hook(**options)
    result = start(**options).value
    puts "\n#{name}: exit #{result[:status]}, #{result[:seconds]}s\n#{result[:err]}" if ENV["SHOW"]
    result
  end

  def assert_silent(result) = assert_equal([0, "", ""], result.values_at(:status, :err, :out))

  def assert_told(result, *texts)
    assert_equal(2, result[:status], result[:err])
    texts.each { |text| assert_includes(result[:err], text) }
  end

  # The processes of the tests that still run
  def running = `pgrep -f '#{@tmp}/tmp/d'`.lines.reject { |pid| pid.to_i == $?.pid }.map(&:to_i).select { |pid| File.exist?("/proc/#{pid}") }

  def log = File.readlines(Dir["#{@tmp}/state/*/log.jsonl"].first).map { |line| JSON.parse(line) }

  # Scene 1: a failure
  def test_failure
    edit("heater.rb", "celsius >= @limit", "celsius <= @limit")
    assert_told(hook, "failed", "HeaterTest#test_hot", "HeaterTest#test_steps", "expected: 3")
  end

  # Scene 2: a survivor. Line 7 was changed; the survivor of line 14 is not told
  def test_survivor
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    result = hook
    assert_told(result, "heater.rb:7: <= -> <", "Decide for each one")
    refute_includes(result[:err], "heater.rb:14")
  end

  # Scene 3: nothing to tell
  def test_nothing
    edit("test/heater_test.rb", "    assert_false", "#{BOUNDARY}    assert_false")
    commit
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_silent(hook)
    assert_operator(log.last["mutants"], :>, 0)
  end

  # Scene 4: edits in a row. The older runs end in silence, and the result of the last content is told once
  def test_edits_in_a_row
    edit("heater.rb", "celsius >= @limit", "while true; end")
    first = start
    sleep 1.5
    edit("heater.rb", "while true; end", "celsius <= @limit")
    second = start
    sleep 0.1
    edit("heater.rb", "celsius <= @limit", "@limit <= celsius")
    third = start
    assert_silent(first.value)
    assert_operator(first.value[:seconds], :<, 3)
    # When the second hook starts after the third edit, it runs the last content, and the third is silent
    told, silent = [second.value, third.value].partition { |result| result[:status] == 2 }
    assert_equal([1, 1], [told.size, silent.size])
    assert_told(told.first, "heater.rb:7: <= -> <")
    assert_silent(silent.first)
    assert_equal("superseded", log.first["result"])
    assert_equal(1, log.count { |entry| entry["result"] == "passed" })
    assert_empty(running)
  end

  def test_the_same_survivor_is_told_once_in_a_session
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_told(hook, "heater.rb:7")
    edit("heater.rb", "class Heater\n", "class Heater\n  # a comment\n")
    assert_silent(hook)
    edit("heater.rb", "celsius - 5", "celsius - 05")
    result = hook
    assert_told(result, "heater.rb:15", "1 more were told before")
    refute_includes(result[:err], "heater.rb:8")
    edit("heater.rb", "# a comment", "# comment")
    assert_told(hook(session: "s2"), "heater.rb:8", "heater.rb:15")
  end

  def test_a_failure_that_stays_is_told_three_times
    edit("heater.rb", "celsius >= @limit", "celsius <= @limit")
    assert_told(hook)
    results = 4.times.map do |i|
      edit("heater.rb", "class Heater\n", "class Heater\n  # #{i}\n")
      hook
    end
    assert_told(results[0], "time 2")
    assert_told(results[1], "time 3", "not told again")
    assert_silent(results[2])
    assert_silent(results[3])
    edit("heater.rb", "celsius <= @limit", "true")
    assert_told(hook, "failed")
  end

  def test_weakening_a_test_shows_the_survivor
    edit("test/heater_test.rb", "    assert_false", "#{BOUNDARY}    assert_false")
    commit
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_silent(hook)
    edit("test/heater_test.rb", BOUNDARY, "")
    assert_told(hook(path: "test/heater_test.rb"), "heater.rb:7")
  end

  def test_survivors_that_a_new_test_leaves_are_told_once_more
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_told(hook, "heater.rb:7", "told once more")
    edit("test/heater_test.rb", "hot?(50)", "hot?(51)")
    result = hook(path: "test/heater_test.rb")
    assert_told(result, "The tests have changed", "heater.rb:7: <= -> <", "None of these is told again")
    refute_includes(result[:err], "told before)")
    edit("test/heater_test.rb", "hot?(51)", "hot?(52)")
    assert_silent(hook(path: "test/heater_test.rb"))
    assert_equal(1, log.last["survived"])
    edit("test/heater_test.rb", "    assert_false", "#{BOUNDARY}    assert_false")
    assert_silent(hook(path: "test/heater_test.rb"))
    assert_equal(0, log.last["survived"])
  end

  def test_a_test_that_inherits_from_a_load_file
    File.write("#{@dir}/fake.rb", "class FakeHeater\n  def limit\n    40\n  end\nend\n")
    File.write("#{@dir}/.picotest-hook.yml", "load_files: [fake.rb, heater.rb]\n")
    edit("test/heater_test.rb", "  def setup\n", "  class Hotter < FakeHeater\n  end\n\n  def setup\n")
    edit("test/heater_test.rb", "Heater.new(40)", "Heater.new(Hotter.new.limit)")
    commit
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_told(hook, "all tests of", "heater.rb:7: <= -> <")
  end

  def test_tests_that_picotest_does_not_find
    FileUtils.mkdir_p("#{@dir}/test/device")
    FileUtils.mv("#{@dir}/test/heater_test.rb", "#{@dir}/test/device/heater_test.rb")
    edit("heater.rb", "celsius >= @limit", "celsius <= @limit")
    assert_silent(hook)
    assert_silent(hook(path: "test/device/heater_test.rb"))
    assert_silent(hook(tool: "Bash"))
    refute(Dir.exist?("#{@tmp}/state"))
  end

  def test_bash
    assert_silent(hook(tool: "Bash"))
    edit("heater.rb", "celsius >= @limit", "celsius <= @limit")
    assert_told(hook(tool: "Bash"), "failed")
    # a command that writes nothing starts no run
    assert_silent(hook(tool: "Bash"))
    assert_equal(1, log.size)
  end

  def test_bash_that_changes_nothing_does_not_stop_the_run
    edit("heater.rb", "celsius >= @limit", "celsius <= @limit")
    run = start
    sleep 0.6
    assert_silent(hook(tool: "Bash"))
    assert_told(run.value, "failed")
  end

  def test_a_test_that_never_ends
    edit("heater.rb", "celsius >= @limit", "while true; end")
    assert_told(hook, "Timed out: 5s")
  end

  def test_syntax_errors
    edit("heater.rb", "celsius >= @limit", "celsius >= (")
    assert_told(hook, "failed", "example/heater.rb:7:", "syntax error")
    edit("heater.rb", "celsius >= (", "celsius >= @limit")
    edit("test/heater_test.rb", "def test_hot", "def test_hot(")
    assert_told(hook(path: "test/heater_test.rb"), "test/heater_test.rb", "compile failed")
  end

  def test_without_the_vm
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_told(hook(env: { "PICOTEST_HOOK_VM" => "/nowhere/picoruby" }), "no PicoRuby VM at /nowhere/picoruby")
  end

  def test_other_files_are_left_alone
    File.write("#{@tmp}/other.rb", "")
    File.write("#{@dir}/note.md", "")
    assert_silent(hook(path: "../other.rb"))
    assert_silent(hook(path: "note.md"))
    refute(Dir.exist?("#{@tmp}/state"))
  end

  def test_a_new_gem_with_mrblib_and_japanese_in_the_c_locale
    FileUtils.mkdir_p(["#{@dir}/gem/mrblib", "#{@dir}/gem/test"])
    File.write("#{@dir}/gem/mrblib/a.rb", "class A\n  # 日本語\n  def big?(n)\n    n > 2 # 境目\n  end\nend\n")
    File.write("#{@dir}/gem/test/a_test.rb", "class ATest < Picotest::Test\n  def test_big\n    assert_true(A.new.big?(9))\n    assert_false(A.new.big?(0))\n  end\nend\n")
    assert_told(hook(path: "gem/mrblib/a.rb", env: { "LC_ALL" => "C" }), "mrblib/a.rb:4: > -> >=", "境目")
  end

  def test_load_files_in_the_config
    git("mv", "heater.rb", "oven.rb")
    commit
    edit("oven.rb", "celsius >= @limit", "@limit <= celsius")
    assert_told(hook(path: "oven.rb"), "Heater")
    File.write("#{@dir}/.picotest-hook.yml", "load_files: [oven.rb]\njobs: 1\n")
    assert_told(hook(path: "oven.rb"), "oven.rb:7: <= -> <")
  end

  def test_a_missing_file_in_the_config
    File.write("#{@dir}/.picotest-hook.yml", "load_files: [nothing.rb]\n")
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_told(hook, "picotest-hook itself failed", "nothing.rb")
  end

  def test_the_time_limit_is_told_once
    File.write("#{@dir}/.picotest-hook.yml", "budget: 0\n")
    edit("heater.rb", "celsius >= @limit", "@limit <= celsius")
    assert_told(hook, "not tried")
    edit("heater.rb", "class Heater\n", "class Heater\n  # a\n")
    assert_silent(hook)
  end

  def test_ending_the_hook_ends_the_run
    edit("heater.rb", "celsius >= @limit", "while true; end")
    input = JSON.generate(session_id: "s", cwd: @dir, tool_name: "Edit", tool_input: { file_path: "#{@dir}/heater.rb" })
    read, write = IO.pipe
    pid = spawn(hook_env, HOOK, in: read)
    write.write(input)
    write.close
    sleep 1.5
    refute_empty(running)
    Process.kill(:TERM, pid)
    Process.wait(pid)
    assert_empty(running)
    # a run that was ended counts as not done
    assert_told(hook, "Timed out")
  end
end
