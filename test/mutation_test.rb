module MutationScenarios
  SOURCE = "class Counter\n  def ready?(n)\n    n > 2\n  end\n\n  def down(n)\n    while 0 < n\n      n = n - 1\n    end\n    n\n  end\nend\n"
  READY = "def test_ready\n    assert_true(Counter.new.ready?(5))\n    assert_false(Counter.new.ready?(2))\n  end\n"
  DOWN = "def test_down\n    assert_equal(0, Counter.new.down(3))\n  end\n"

  def setup
    @dir = shell("mktemp -d").split("\n").first
    shell("mkdir #{@dir}/tests #{@dir}/tmp")
    write("source.rb", SOURCE)
  end

  def teardown
    shell("rm -rf #{@dir}") if @dir
  end

  def shell(command)
    io = IO.popen(command)
    output = io.read
    io.close
    output
  end

  def write(name, source)
    File.open("#{@dir}/#{name}", "w") { |f| f.print source }
  end

  def write_test(name, *methods)
    write("tests/#{name.downcase}_test.rb", "class #{name}Test < Picotest::Test\n  #{methods.join("\n  ")}end\n")
  end

  # The mutant that changes the first `before` after `within`
  def mutant(before, after, within: "", source: SOURCE)
    offset = source.index(before, source.index(within))
    { line: source[0, offset].split("\n", -1).size, offset: offset, before: before, after: after }
  end

  def mutation_script(body)
    mrblib = "#{ENV["PICO_TEST_DIR"]}/../mrblib"
    "require 'picotest'\nrequire 'picotest-parallel'\nload '#{mrblib}/picotest-mutation.rb'\n" \
      "unless RUBY_ENGINE == 'ruby'\n  load '#{mrblib}/picotest-mutation/mutant.rb'\n  load '#{mrblib}/picotest-mutation/mutants.rb'\nend\n#{body}"
  end

  def run_mutations(mutants, jobs: 2, timeout: 5, env: "", load_files: "['#{@dir}/source.rb']")
    write("run.rb", mutation_script(<<~RUBY))
      dir = '#{@dir}/tests'
      entries = Dir.entries(dir).select { |name| name.end_with?('_test.rb') }.sort.map { |name| dir + '/' + name }
      runner = Picotest::Runner.new(dir, tmpdir: '#{@dir}/tmp', entries: entries, load_files: #{load_files})
      result = runner.run_mutations('#{@dir}/source.rb', #{mutants.inspect}, jobs: #{jobs}, timeout: #{timeout})
      result.each { |verdict, found| puts verdict.to_s + '=' + found.map { |m| m[:after] }.join(',') }
    RUBY
    shell("env #{env} #{runner_command} #{@dir}/run.rb 2>&1")
  end

  def find(source)
    write("found.rb", source)
    write("find.rb", mutation_script("begin\n  Picotest::Mutants.find(File.read('#{@dir}/found.rb')).each { |m| puts [m[:line], m[:offset], m[:before], m[:after]].join('|') }\nrescue ArgumentError => e\n  puts e.message\nend\n"))
    shell("#{runner_command} #{@dir}/find.rb 2>/dev/null").split("\n")
  end

  def test_a_mutant_that_a_test_notices_is_detected_and_the_others_survive
    write_test("Ready", READY)
    output = run_mutations([mutant(">", ">="), mutant("2", "3"), mutant("0", "1", within: "while")])

    assert_true(output.include?("detected=>=\n"))
    assert_true(output.include?("timed_out=\n"))
    assert_true(output.include?("survived=3,1\n"))
    assert_true(output.include?("Survived: #{@dir}/source.rb:3: 2 -> 3"))
    assert_true(output.include?("Mutants: 3, detected: 1, timed out: 0, survived: 2"))
  end

  def test_a_mutant_that_runs_out_of_time_is_not_counted_as_detected
    write_test("Down", DOWN)
    output = run_mutations([mutant("-", "+"), mutant("0", "1", within: "while")], timeout: 1)

    assert_true(output.include?("detected=1\n"))
    assert_true(output.include?("timed_out=+\n"))
    assert_equal("", shell("ps -A -o args | grep '^[^ ]* *#{@dir}/tmp'"))
  end

  def test_a_failing_test_counts_before_a_test_that_runs_out_of_time
    write_test("Adown", DOWN)
    write_test("Bready", "def test_minus\n    assert_true(File.read(__FILE__).include?('n - ' + '1'))\n  end\n")
    [1, 2].each do |jobs|
      output = run_mutations([mutant("-", "+")], jobs: jobs, timeout: 1)
      assert_true(output.include?("Mutants: 1, detected: 1, timed out: 0, survived: 0"))
    end
  end

  def test_a_vm_that_ignores_term_is_ended_too
    write_test("Down", DOWN)
    write("stubborn", "#!/bin/sh\ntrap '' TERM\n#{ENV["RUBY"]} \"$@\"\nexit $?\n")
    shell("chmod +x #{@dir}/stubborn")
    output = run_mutations([mutant("-", "+")], timeout: 1, env: "RUBY=#{@dir}/stubborn")

    assert_true(output.include?("Mutants: 1, detected: 0, timed out: 1, survived: 0"))
  end

  def test_a_mutant_that_prints_without_end_runs_out_of_time
    source = "class Counter\n  def print_all(n)\n    while 0 < n\n      puts 'x' * 1000\n      n = n - 1\n    end\n    n\n  end\nend\n"
    write("source.rb", source)
    write_test("Print", "def test_print\n    assert_equal(0, Counter.new.print_all(3))\n  end\n")
    output = run_mutations([mutant("-", "+", source: source)], timeout: 1)

    assert_true(output.include?("Mutants: 1, detected: 0, timed out: 1, survived: 0"))
  end

  # Six mutants print until the last one has printed 20 MB. One printer alone leaves gaps on a busy machine, and a runner
  # that reads only the first VM with output gets to the last one through them.
  def test_mutants_that_keep_printing_do_not_hold_up_another
    source = "class Talk\n  def talk(dir)\n    n = 1\n    return true if n == 1\n    text = 'x' * 1000000\n" \
             "    if n < 8\n      print text until File.exist?(dir + '/done')\n    else\n      20.times { print text }\n" \
             "      File.open(dir + '/done', 'w') { |f| f.print 'x' }\n    end\n    true\n  end\nend\n"
    write("source.rb", source)
    write_test("Talk", "def test_talk\n    assert_true(Talk.new.talk('#{@dir}'))\n  end\n")
    output = run_mutations((2..8).map { |n| mutant("1", n.to_s, source: source) }, jobs: 7, timeout: 10)

    assert_true(output.include?("Mutants: 7, detected: 0, timed out: 0, survived: 7"))
  end

  def test_a_mutant_that_breaks_the_script_is_detected
    write_test("Ready", READY)
    output = run_mutations([mutant("class Counter", "raise 'x'\nclass Counter")])

    assert_true(output.include?("Mutants: 1, detected: 1,"))
  end

  def test_jobs_mutants_run_at_the_same_time
    source = "class Meet\n  def met?(dir)\n    n = 1\n    return true if n == 1\n    File.open(dir + '/' + n.to_s, 'w') { |f| f.print 'x' }\n" \
             "    deadline = Time.now.to_f + 10\n    sleep 0.05 while !File.exist?(dir + '/' + (5 - n).to_s) && Time.now.to_f < deadline\n" \
             "    File.exist?(dir + '/' + (5 - n).to_s)\n  end\nend\n"
    write("source.rb", source)
    write_test("Meet", "def test_met\n    assert_true(Meet.new.met?('#{@dir}'))\n  end\n")
    output = run_mutations([mutant("1", "2", source: source), mutant("1", "3", source: source)], timeout: 20)

    assert_true(output.include?("survived=2,3\n"))
  end

  def test_every_mutant_has_a_temporary_directory_of_its_own_and_none_is_left
    write_test("Own", "def test_own\n    file = ENV['TMPDIR'] + '/used'\n    assert_false(File.exist?(file))\n" \
                      "    File.open(file, 'w') { |f| f.print 'x' }\n    assert_true(File.exist?(file))\n  end\n")
    output = run_mutations([mutant("2", "3"), mutant("2", "4")], jobs: 1)

    assert_true(output.include?("survived=3,4\n"))
    assert_equal("", shell("ls #{@dir}/tmp"))
  end

  def test_the_start_command_reaches_every_vm
    write_test("Env", "def test_env\n    assert_equal('yes', ENV['FROM_COMMAND'])\n  end\n")
    output = run_mutations([mutant("2", "3")], env: "RUBY=\"env FROM_COMMAND=yes #{ENV["RUBY"]}\"")

    assert_true(output.include?("survived=3\n"))
  end

  def test_tests_that_fail_before_any_change_stop_the_run
    write_test("Broken", "def test_broken\n    assert_equal('one', 'two')\n  end\n")
    output = run_mutations([mutant("2", "3")])

    assert_true(output.include?("BrokenTest failed before any change"))
    assert_true(output.include?("two"))
    assert_false(output.include?("Mutants:"))
    assert_equal("", shell("ls #{@dir}/tmp"))
  end

  def test_a_start_command_that_does_not_exist_stops_the_run
    write_test("Ready", READY)
    output = run_mutations([mutant("2", "3")], env: "RUBY=/no/such/vm")

    assert_true(output.include?("ReadyTest failed before any change (exit 127)"))
    assert_false(output.include?("Mutants:"))
  end

  def test_tests_that_judge_nothing_stop_the_run
    write_test("Hollow", "def test_nothing\n  end\n")
    assert_true(run_mutations([mutant("2", "3")]).include?("no test judged anything"))
  end

  def test_a_test_file_that_does_not_load_stops_the_run
    write_test("Ready", READY)
    write("tests/broken_test.rb", "raise 'broken file'\n")
    assert_true(run_mutations([mutant("2", "3")]).include?("broken file"))
  end

  def test_no_test_file_stops_the_run
    assert_true(run_mutations([mutant("2", "3")]).include?("no test class"))
  end

  def test_what_cannot_be_run_is_an_argument_error
    write_test("Ready", READY)
    assert_true(run_mutations([mutant("2", "3")], jobs: 0).include?("jobs must be a positive Integer"))
    assert_true(run_mutations([mutant("2", "3")], timeout: 0).include?("timeout must be a positive number"))
    assert_true(run_mutations([mutant("2", "3")], load_files: "[]").include?("is not in load_files"))
    assert_true(run_mutations([mutant("2", "3").merge(before: "7")]).include?("line 3 is not 7"))
  end

  def test_find_swaps_operators
    assert_equal(["1|2|>=|>", "1|5|1|2"], find("a >= 1"))
    assert_equal(["1|2|&&|||"], find("a && b"))
    assert_equal(["1|2|+|-"], find("a + b"))
    assert_equal([], find("-a"))
  end

  def test_find_changes_literals_and_conditions
    assert_equal(["1|4|0x0F|16"], find("a = 0x0F"))
    assert_equal(["1|4|true|false"], find("a = true"))
    assert_equal(["1|5|b|!(b)"], find("a if b"))
    assert_equal(["1|9|b|!(b)"], find("a unless b"))
  end

  def test_find_makes_each_statement_of_a_method_nil_unless_it_is_nil
    assert_equal(["2|8|a|nil", "3|12|b|nil"], find("def x\n  a\n  b\nend"))
    assert_equal(["2|8|a|nil"], find("def x\n  a\n  nil\nend"))
    assert_equal([], find("def x\n  nil\nend"))
  end

  def test_find_makes_each_statement_nil_in_a_method_with_a_rescue_or_an_ensure_too
    assert_equal(["2|8|a|nil", "4|21|b|nil", "6|34|c|nil", "8|43|d|nil", "10|54|e|nil"],
                 find("def x\n  a\nrescue A\n  b\nrescue B\n  c\nelse\n  d\nensure\n  e\nend"))
    assert_equal(["2|8|a|nil"], find("def x\n  a\nensure\nend"))
    assert_equal([], find("def x\nrescue\nend"))
  end

  def test_find_counts_in_bytes
    source = "a = 'あ'\nb = 1"
    assert_equal(["2|14|1|2"], find(source))
  end

  def test_find_refuses_a_source_that_does_not_parse
    assert_equal(["the source does not parse"], find("def"))
  end
end

class PicorubyMutationTest < Picotest::Test
  include MutationScenarios

  def runner_command
    @prism ||= shell("cd #{ENV["PICO_TEST_DIR"]}/.. && env -u RUBYLIB bundle info --path prism").split("\n").first
    "#{ENV["RUBY"]} -I #{@prism}/lib"
  end
end

class CrubyMutationTest < Picotest::Test
  include MutationScenarios

  def runner_command
    "ruby"
  end
end
