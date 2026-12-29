# picoruby-picotest-mutation

Mutation testing on
[picoruby-picotest](https://github.com/picoruby/picoruby/tree/master/mrbgems/picoruby-picotest).
It changes one place of a source, runs the tests, and reports the changes that no test noticed.

It has two parts, which do not call each other:

- `Picotest::Mutants.find(source)` finds the places to change, with
  [picoruby-prism](https://github.com/picoruby/picoruby/tree/master/mrbgems/picoruby-prism). It runs nothing.
- `Picotest::Runner#run_mutations` runs the tests on each changed source. It does not parse Ruby.

A [hook for Claude Code](#hook-for-claude-code) in `hook/` runs both in the background, on the lines that Claude changes.

Each test class runs on each changed source in a VM process of its own, up to `jobs` of them at the same
time, over [picoruby-picotest-parallel](https://github.com/minishibakobo/picoruby-picotest-parallel). Each process
has a time limit and a temporary directory of its own.

What starts the VM is one command, the environment variable `RUBY` of picotest. An emulator goes there,
so this gem has no code for one. See [Environments](#environments).

## Installation

picoruby-picotest-mutation is an mrbgem. Add it to the build config of the PicoRuby on your development machine:

```ruby
conf.gem github: "minishibakobo/picoruby-picotest-mutation", checksum_hash: "87e0297a0e99ac684fd76638ea7d3407b5a40149"
```

This line is all, on top of `build_config/default.rb` of PicoRuby 4.1.0. `example/host.rb` is such a config.
It brings picoruby-picotest-parallel, at the commit in `mrbgem.rake`. A line of your own for that gem wins.
Without `checksum_hash`, the build takes the newest commit when it first clones the gem, and stays there until `build/repos` is deleted.
The firmware of a board does not need this gem.

The rest that this gem needs is in that build: picoruby-picotest, picoruby-prism, and the prism gem in `build/host/lib/picoruby/gems`.
A build config that does not start from `default.rb` needs those too. picoruby-prism's README says how.

`run_mutations` uses the commands `timeout` (coreutils of GNU or uutils), `env`, `mktemp`, `mkdir`, `rm` and `pkill`.

## Usage

Write it as a task in the `Rakefile`, and run it with [picorake](https://github.com/minishibakobo/picorake), the rake of PicoRuby.
The task calls this gem directly, in the VM that has it. `example/Rakefile`:

```ruby
# For picorake on the VM of host.rb. CRuby's rake can read this file, but it has no picotest to run the tasks with.
SOURCE = "heater.rb"
JOBS = (ENV["JOBS"] || 4).to_i

# in a method, so that CRuby's rake can read a Rakefile that has its tasks too
def runner
  require "picotest"
  require "picotest-parallel"
  require "picotest-mutation"
  # the VM that runs each test class
  ENV["RUBY"] ||= "picoruby"
  # the prism gem that the build of PicoRuby puts beside bin/
  $LOAD_PATH.concat Dir["#{RbConfig::CONFIG["prefix"]}/lib/picoruby/gems/gems/prism-*/lib"]
  Picotest::Runner.new("test", load_files: [SOURCE])
end

task default: :test

desc "Run the tests"
task :test do
  errors = runner.run_parallel(jobs: JOBS)
  abort "#{errors} errors" if 0 < errors
end

desc "Run the tests on each changed source"
task :mutation do
  tests = runner
  mutants = Picotest::Mutants.find(File.read(SOURCE))
  result = tests.run_mutations(SOURCE, mutants, jobs: JOBS, timeout: (ENV["TIMEOUT"] || 5).to_f)
  abort "#{result[:survived].size} mutants survived" unless result[:survived].empty?
end
```

### Which rake

A project with PicoRuby tends to have both: `rake` of CRuby, and `picorake`. In this repository:

| Task | `rake` (CRuby) | `picorake` (PicoRuby) |
|---|---|---|
| Build the VM: `Rakefile` of PicoRuby | yes | no |
| `test` and `mutation`: `example/Rakefile` | no, it has no picotest | yes |
| `lint` and `test` of this gem: `Rakefile` at the root | yes | yes, as `pico rake` |

One `Rakefile` can have the tasks of both. Then `require` picotest inside the task, as above: at the top of the file,
it would stop `rake` for every other task too.

### Run the example

Build the VM with CRuby's `rake`, and get picorake, from the root of this repository. The build takes some minutes, and
needs a C compiler and OpenSSL too.

```sh
mkdir -p vendor
curl -fsSL https://github.com/picoruby/picoruby/releases/download/4.1.0/picoruby-4.1.0.tar.gz | tar xz -C vendor
MRUBY_CONFIG=$PWD/example/host.rb rake -C vendor/picoruby-4.1.0
git clone -q https://github.com/minishibakobo/picorake vendor/picorake
git -C vendor/picorake checkout -q f8a142b
```

The tasks of the example run with `picorake`:

```sh
export PATH=$PWD/vendor/picoruby-4.1.0/build/host/bin:$PWD/vendor/picorake/exe:$PATH
cd example
picorake mutation
```

```
Running tests in /path/to/picoruby-picotest-mutation/example/test
Timed out: heater.rb:14: - -> +
Survived: heater.rb:7: >= -> >
Survived: heater.rb:14: 5 -> 6
Mutants: 10, detected: 7, timed out: 1, survived: 2
2 mutants survived
```

The task exits with 1 while a mutant survives. The first survivor says that no test asks about a temperature that is exactly the limit.
`picorake test` runs the same tests once, on the unchanged source.

### What to know

- `jobs` is required, and is a positive Integer.
- The source must be one of `load_files`: picotest embeds those in the script of each test class.
- `run_mutations` returns `{ detected: [...], timed_out: [...], survived: [...] }`. A mutant is
  `{ line:, offset:, before:, after: }`, with `offset` in bytes, so a list from elsewhere works too.
  `before` must be what the source has at `offset`. If not, `run_mutations` raises `ArgumentError`.
- `timeout` is in seconds, for one test class on one changed source. The default is 10.
- A mutant is **detected** when a test fails or its VM ends abnormally, **timed out** when no test failed and
  one ran out of time, and **survived** when every test passed. No more tests of a mutant start after one has detected it.
  The mutants that were detected are counted, but not printed.
- The tests run on the unchanged source first. If they fail, run out of time or judge nothing, `run_mutations`
  raises: every mutant would look detected.
- The temporary directory of a process is in its `TMPDIR`. All of them are deleted at the end.
  They are made in the `tmpdir:` of `Picotest::Runner.new`.
- The processes share the files, the network and everything else of the machine. See [Isolation](#isolation).
- `run_mutations` and `find` run on CRuby too, with the `mrblib` directories of the gems and the prism gem on the load path.

### What `find` changes

| In the source | Changed to |
|---|---|
| `>=` `>` `<=` `<` `==` `!=` | `>` `>=` `<` `<=` `!=` `==` |
| `+` `-` `*` `/` `%` | `-` `+` `/` `*` `*` |
| `<<` `>>` <code>&#124;</code> `&` | `>>` `<<` `&` <code>&#124;</code> |
| `&&` `and`, <code>&#124;&#124;</code> `or` | <code>&#124;&#124;</code>, `&&` |
| an Integer | the Integer plus 1 |
| `true` `false` | `false` `true` |
| the condition of `if`, `elsif`, `unless` or `? :` | `!(condition)` |
| each statement of a method | `nil` |

The last row takes the statements of the method's own `rescue`, `else` and `ensure` too. A change that does not parse is left out.
`find` raises `ArgumentError` when the source itself does not parse.

## Hook for Claude Code

`hook/` has a hook that watches the tests an AI writes. Each time Claude Code changes a `.rb`, it runs the picotest of that gem in the
background, and then the mutants of the changed lines. It wakes Claude for a failure or a survivor, and is silent otherwise.
It comes with the `conf.gem` line above, in `build/repos/host/picoruby-picotest-mutation/hook` of PicoRuby, and is not part of the VM.
It runs on CRuby. [hook/README.md](hook/README.md) says how to set it up.

## Isolation

A mutant is your code with one place wrong: a condition is negated, a number is one more, a path is `nil`.
If the code deletes files or talks to other machines, run it in a container or on QEMU.

**In a container**, run the whole task. This one has no network, and can read the repository but not write to it.
From the root of the repository, with the `PATH` from above:

```sh
docker run --rm --network none -v "$PWD:$PWD:ro" -w "$PWD/example" -e PATH ubuntu:24.04 picorake mutation
```

The image must be of the same system as the one that built the VM, with OpenSSL and `pkill` in it. This was tried on Ubuntu 24.04, with
the image made from the archive of Ubuntu Base 24.04.4 (`docker import`), not with the one of Docker Hub.

**On QEMU**, use one that emulates a whole machine: the tests of [ESP32-S3 on QEMU](#esp32-s3-on-qemu) have the files of the flash image only.
Whether they can reach the network was not tried. To cut the network off, take the container.

`qemu-arm` and `unshare -n` are not enough. A test under `qemu-arm` deletes the real files, and `unshare -n` takes away
the network only.

## Environments

`run`, `run_parallel` and `run_mutations` all start a test with `RUBY` and the path of a script.
`run_mutations` puts the time limit before it:

```
env TMPDIR=<directory> timeout -k 1 <seconds> $RUBY <script>
```

A command fits in `RUBY` when it

- takes the absolute path of a script as its last argument, and can read that file,
- writes the output of the script to its standard output, and nothing in the lines from the last `----` on,
- exits with 0 only when the script ended normally. 124 counts as timed out, as with `timeout`,
  and so does 137 (KILL) once the time is over,
- keeps the path of the script in the arguments of its processes. A VM that still runs 3 seconds after its time limit is ended with
  `pkill -KILL -f` and the directory in that path.

The VM in the environment needs picotest. It needs neither this gem nor Prism.
The mutants are found and judged on the host. Only the tests run in the environment.

The commands from here on run in `example`, with the `PATH` from above. `picorake test` needs nothing from this gem: `RUBY` is enough.

### 32-bit ARM

`example/arm.rb` builds a 32-bit ARM VM, which `qemu-arm` runs (Linux only). The build is for CRuby's `rake`. On Ubuntu:

```sh
apt-get update -qq
apt-get install -y -qq qemu-user gcc-arm-linux-gnueabihf g++-arm-linux-gnueabihf
MRUBY_CONFIG=$PWD/arm.rb rake -C ../vendor/picoruby-4.1.0
```

```sh
arm=$PWD/../vendor/picoruby-4.1.0/build/mutation-arm/bin/picoruby
RUBY="qemu-arm $arm" picorake test
RUBY="qemu-arm $arm" picorake mutation
```

### Without the network

This needs root here:

```sh
RUBY="unshare -n picoruby" picorake mutation
```

### ESP32-S3 on QEMU

`qemu-system-xtensa` boots a whole firmware from a flash image. It takes no script and gives no exit status, and
the boot log is in its output, so it does not fit in `RUBY` by itself. A gate that boots a firmware with one fixed probe and
looks for a marker in the log, such as `lib/qemu_gate.rb` of stackchan-picoruby, does not fit for the same reasons.

`tools/esp32/qemu_vm` of [R2P2-dev-harness](https://github.com/minishibakobo/R2P2-dev-harness) puts the script into the
flash image, boots, and gives back the output and the exit status of the script. It fits as it is. Its firmware has no
picotest, so picotest goes in through two more variables (Linux x86_64). The setup is for CRuby's `rake`:

```sh
git clone -q https://github.com/minishibakobo/R2P2-dev-harness ../vendor/R2P2-dev-harness
git -C ../vendor/R2P2-dev-harness checkout -q 3babfbe
git clone -q https://github.com/minishibakobo/picoruby-selfhost ../vendor/picoruby-selfhost
git -C ../vendor/picoruby-selfhost checkout -q 4084d74
rake -C ../vendor/R2P2-dev-harness esp32:qemu:setup
```

```sh
vendor=$(cd ../vendor && pwd)
esp32="env PICO_PICOTEST=$vendor/picoruby-4.1.0/mrbgems/picoruby-picotest/mrblib \
  RUBYLIB=$vendor/picoruby-selfhost/lib/pico/shim \
  $vendor/R2P2-dev-harness/tools/esp32/qemu_vm"
RUBY=$esp32 picorake test
RUBY=$esp32 JOBS=2 TIMEOUT=30 picorake mutation
```

One QEMU uses two cores, and `qemu_vm` makes the others wait. The wait counts in `timeout`, so `jobs` is at most half of the cores.
It says nothing about the peripherals or the speed of a board.

## Development

The repository is a project of [`pico`](https://github.com/minishibakobo/picoruby-selfhost), as picoruby-picotest-parallel is.
The tests run the finder and the runner on PicoRuby 4.1.0 and on the CRuby in `.ruby-version`.
They need `pico` on `PATH`, and PicoRuby 4.1.0 installed as its README says. The tests of `hook/` run after them, on the VM of [Run the example](#run-the-example).
`pico.lock` has the versions of what `pico` gets.

```sh
bundle install
bundle exec rake lint test
```

That is CRuby's rake. `pico rake lint test` runs the same `Rakefile` with picorake.

GitHub Actions runs `rake lint test` on each pull request and each push to `main` (`.github/workflows/test.yml`).

## License

MIT (see `LICENSE`).
