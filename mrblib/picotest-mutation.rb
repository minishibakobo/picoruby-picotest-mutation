require "picotest"
require "picotest-parallel"
if RUBY_ENGINE == "ruby"
  require_relative "picotest-mutation/mutant"
  require_relative "picotest-mutation/mutants"
end

module Picotest
  class Runner
    # What `timeout` exits with when the time is over, and when it had to send KILL
    TIMED_OUT = 124
    KILLED = 137
    OUTPUT_KEPT = 1_000_000
    # seconds after its time limit until this gem ends a test by itself. `timeout -k 1` needs 1.
    KILL_WAIT = 3

    # Runs every test class once for each mutant of source_path, which is one of load_files.
    # Returns { detected: [...], timed_out: [...], survived: [...] } with the mutants as they were given.
    def run_mutations(source_path, mutants, jobs:, timeout: 10)
      raise ArgumentError, "jobs must be a positive Integer" unless jobs.is_a?(Integer) && 0 < jobs
      raise ArgumentError, "timeout must be a positive number of seconds" unless timeout.is_a?(Numeric) && 0 < timeout
      raise ArgumentError, "#{source_path} is not in load_files" unless @load_files.include?(source_path)
      @mutation_dir = mutation_shell("mktemp -d '#{@tmpdir}/mutation.XXXXXX'").strip
      raise "no directory can be made in #{@tmpdir}" if @mutation_dir.empty?
      @mutation_timeout = timeout
      tests = mutation_tests
      source = File.read(source_path)
      mutation_check_unchanged(tests, jobs)
      jobs_to_start = mutants.each_with_index.flat_map do |mutant, i|
        tests.map { |test| test.merge(number: i + 1, changed: Mutant.apply(source, mutant)) }
      end
      noticed = {}
      mutation_each_finished(jobs_to_start, jobs, source_path, noticed) do |job|
        verdict = mutation_verdict(job)
        # a failing test says more than a test that ran out of time, whichever ends first
        noticed[job[:number]] = verdict if verdict == :detected || (verdict == :timed_out && !noticed[job[:number]])
      end
      mutation_report(source_path, mutants, noticed)
    ensure
      mutation_shell("rm -rf '#{@mutation_dir}'") if @mutation_dir && !@mutation_dir.empty?
      @test_classes.each do |klass|
        Object.send(:remove_const, klass.to_s) if Object.const_defined?(klass.to_s)
      end
    end

    # Loads the test files here, to know their classes
    def mutation_tests
      tests = []
      mutation_inside("#{@mutation_dir}/classes") { parallel_queue(@entries, tests) }
      raise "a test file does not load: #{@load_crashes.map { |crash| crash[:message] }.join(", ")}" unless @load_crashes.empty?
      raise "no test class in #{@entries.inspect}" if tests.empty?
      tests.map { |test| { class_name: test[:name], entry: test[:entry] } }
    end

    # A test that fails before anything is changed would count every mutant as detected
    def mutation_check_unchanged(tests, jobs)
      judged = false
      mutation_each_finished(tests.map { |test| test.merge(number: 0) }, jobs, nil, {}) do |job|
        verdict = mutation_verdict(job)
        unless verdict == :survived
          puts job[:output]
          puts File.read(job[:error_file])
          raise "#{job[:class_name]} #{verdict == :timed_out ? "timed out" : "failed"} before any change (exit #{job[:status]}): #{job[:cmd]}"
        end
        judged ||= 0 < job[:result]["success_count"]
      end
      raise "no test judged anything" unless judged
    end

    # Keeps up to `jobs` VMs running. Skips a mutant that a test has detected already.
    def mutation_each_finished(queue, jobs, source_path, noticed)
      running = []
      until queue.empty? && running.empty?
        while running.size < jobs && (test = queue.shift)
          running << mutation_start(test, source_path) unless noticed[test[:number]] == :detected
        end
        next if running.empty?
        ready = IO.select(running.map { |job| job[:io] }, nil, nil, 1)
        running.each { |job| mutation_kill(job) if @mutation_timeout + KILL_WAIT < Time.now.to_f - job[:started] }
        next if ready.nil?
        # all of them: the first one alone could be a mutant that prints without end, and the others would wait until their time is over
        ready[0].each do |io|
          job = running.find { |candidate| candidate[:io] == io }
          begin
            job[:output] << io.sysread(4096)
            # a mutant can print without end; the result is in the last lines
            job[:output] = job[:output].byteslice(-OUTPUT_KEPT, OUTPUT_KEPT) if OUTPUT_KEPT * 2 < job[:output].bytesize
          rescue EOFError
            running.delete(job)
            job[:io].close
            job[:status] = $?.is_a?(Integer) ? $? : $?.exitstatus
            job[:error].close
            job[:seconds] = Time.now.to_f - job[:started]
            yield job
          end
        end
      end
    ensure
      running&.each do |job|
        mutation_kill(job)
        job[:io].close
      end
    end

    # The KILL of the `timeout` of uutils reaches its child only. A VM below that one stays, and holds the output open.
    # Every process of a job has the directory of the job in its arguments; the brackets keep this command out of the match.
    def mutation_kill(job)
      job[:killed] = true
      mutation_shell("pkill -KILL -f '[#{job[:dir][0]}]#{job[:dir][1..]}/'")
    end

    # Writes the script of one test class with the changed source in it, into a directory of its own
    def mutation_start(test, source_path)
      dir = "#{@mutation_dir}/#{test[:number]}/#{test[:class_name]}"
      load_files = @load_files
      ruby_path = @ruby_path
      mutation_inside(dir) do
        if test[:changed]
          changed_path = "#{dir}/changed.rb"
          File.open(changed_path, "w") { |f| f.print test[:changed] }
          @load_files = load_files.map { |path| path == source_path ? changed_path : path }
        end
        script = parallel_script(Object.const_get(test[:class_name]), test[:entry])
        @ruby_path = "env TMPDIR='#{dir}/tmp' timeout -k 1 #{@mutation_timeout} #{ruby_path}"
        parallel_start(test.merge(dir: dir, name: test[:class_name], file: script, started: Time.now.to_f))
      end
    ensure
      @load_files = load_files
      @ruby_path = ruby_path
    end

    def mutation_inside(dir)
      tmpdir = @tmpdir
      mutation_shell("mkdir -p '#{dir}/tmp'")
      @tmpdir = dir
      yield
    ensure
      @tmpdir = tmpdir
    end

    def mutation_verdict(job)
      return :timed_out if job[:status] == TIMED_OUT || job[:killed]
      return :timed_out if job[:status] == KILLED && @mutation_timeout <= job[:seconds]
      json = job[:output].split(SEPARATOR).last
      return :detected if job[:status] != 0 || json.nil?
      job[:result] = JSON.parse(json)
      noticed = job[:result]["failures"] + job[:result]["exceptions"] + job[:result]["crashes"]
      noticed.empty? ? :survived : :detected
    rescue JSON::JSONError
      :detected
    end

    def mutation_report(source_path, mutants, noticed)
      result = { detected: [], timed_out: [], survived: [] }
      mutants.each_with_index { |mutant, i| result[noticed[i + 1] || :survived] << mutant }
      { "Timed out" => :timed_out, "Survived" => :survived }.each do |title, verdict|
        result[verdict].each { |m| puts "#{title}: #{source_path}:#{m[:line]}: #{m[:before]} -> #{m[:after]}" }
      end
      puts "Mutants: #{mutants.size}, detected: #{result[:detected].size}, timed out: #{result[:timed_out].size}, survived: #{result[:survived].size}"
      result
    end

    def mutation_shell(command)
      io = IO.popen(command)
      output = io.read
      io.close
      output.to_s
    end
  end
end
