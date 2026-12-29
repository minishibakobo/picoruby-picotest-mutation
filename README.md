# picoruby-picotest-mutation

Mutation testing on
[picoruby-picotest](https://github.com/picoruby/picoruby/tree/master/mrbgems/picoruby-picotest).
It changes one place of a source, runs the tests, and reports the changes that no test noticed.

It has two parts, which do not call each other:

- `Picotest::Mutants.find(source)` finds the places to change, with
  [picoruby-prism](https://github.com/picoruby/picoruby/tree/master/mrbgems/picoruby-prism). It runs nothing.
- `Picotest::Runner#run_mutations` runs the tests on each changed source. It does not parse Ruby.

Each test class runs on each changed source in a VM process of its own, up to `jobs` of them at the same
time, over [picoruby-picotest-parallel](https://github.com/minishibakobo/picoruby-picotest-parallel). Each process
has a time limit and a temporary directory of its own.

What starts the VM is one command, the environment variable `RUBY` of picotest. An emulator or a sandbox
goes there, so this gem has no code for them. See [Environments](#environments).

## Installation

### In your build config

Add these lines to the build config of a host VM of PicoRuby 4.1.0 (tried on Linux):

```ruby
# before any gem. build_config/default.rb of PicoRuby has this line already
conf.cc.defines << "MRC_PRISM_SERIALIZATION"

conf.gem github: "minishibakobo/picoruby-picotest-parallel", checksum_hash: "e97d993c6eeddac7a331f94a6a1be81803bca3a1"
conf.gem github: "minishibakobo/picoruby-picotest-mutation", checksum_hash: "73fb65b0b7fff1521568ccfe88e0c9b8e47c164c"
```

- `checksum_hash` is the 40 digits of a commit. For a newer version, put a newer commit there.
- picoruby-picotest-parallel needs a line of its own: without it the build stops with `mgem not found`.
  picoruby-picotest and picoruby-prism are part of PicoRuby and come in by themselves.
- Without the define, the build does not link: `pm_serialize_parse` is an undefined reference.
- The Ruby files of the prism gem use more gems, such as picoruby-strscan and mruby-struct. `build_config/default.rb` has them.
  For a smaller VM, take the list in `example/host.rb`.

The VM also needs the [Ruby files of the prism gem](#the-ruby-files-of-prism) when it runs `Picotest::Mutants.find`.

### The VM of the examples

These commands build the host VM with this gem in it (`example/host.rb`), from the root of this repository.
They need a CRuby, a C compiler and OpenSSL.

```sh
git clone -q --depth 1 --branch 4.1.0 https://github.com/picoruby/picoruby vendor/picoruby
git -C vendor/picoruby submodule --quiet update --init --depth 1 \
  mrbgems/mruby-compiler mrbgems/mruby-bin-mrbc mrbgems/picoruby-machine/lib/estalloc \
  mrbgems/picoruby-mruby/lib/mruby mrbgems/picoruby-mrubyc/lib/mrubyc \
  mrbgems/picoruby-littlefs/lib/littlefs mrbgems/picoruby-regexp_light/lib/regex_light
MRUBY_CONFIG=$PWD/example/host.rb rake -C vendor/picoruby all
```

### The Ruby files of prism

picoruby-prism reads its Ruby files from the prism gem of the same version. `-I` puts them on the load path (see [Usage](#usage)):

```sh
(cd vendor && gem fetch prism -v 2.1.0 --platform ruby && gem unpack prism-2.1.0.gem)
```

`run_mutations` uses the commands `timeout` (coreutils of GNU or uutils), `env`, `mktemp`, `mkdir`, `rm` and `pkill`.

### On CRuby

Both parts run on CRuby too. Put the `mrblib` directories of picoruby-picotest, picoruby-picotest-parallel and this gem
on the load path. `Picotest::Mutants.find` needs the prism gem.

## Usage

`example/run_mutations.rb`:

```ruby
require "picotest"
require "picotest-parallel"
require "picotest-mutation"

source = "example/heater.rb"
mutants = Picotest::Mutants.find(File.read(source))
runner = Picotest::Runner.new("example/test", load_files: [source])
result = runner.run_mutations(source, mutants, jobs: (ENV["JOBS"] || 4).to_i, timeout: (ENV["TIMEOUT"] || 5).to_f)
exit result[:survived].empty? ? 0 : 1
```

```sh
host=$PWD/vendor/picoruby/build/mutation-host/bin/picoruby
prism=$PWD/vendor/prism-2.1.0/lib
RUBY=$host $host -I $prism example/run_mutations.rb
```

```
Running tests in /path/to/picoruby-picotest-mutation/example/test
Timed out: example/heater.rb:14: - -> +
Survived: example/heater.rb:7: >= -> >
Survived: example/heater.rb:14: 5 -> 6
Mutants: 10, detected: 7, timed out: 1, survived: 2
```

The script exits with 1 while a mutant survives. The first survivor says that no test asks about a temperature that is exactly the limit.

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
- The processes still share the working directory, the network and everything else of the machine.

What `find` changes:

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

The last row leaves out a method whose body has a `rescue` or an `ensure` of its own. A change that does not parse is left out.
`find` raises `ArgumentError` when the source itself does not parse.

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
A container or a micro VM is a layer outside this gem. None has been tried.

### The same tests in several environments

This is not mutation testing, and it needs nothing from this gem: `RUBY` is enough.

`example/arm.rb` builds a 32-bit ARM VM. On Ubuntu:

```sh
apt-get update -qq
apt-get install -y -qq qemu-user gcc-arm-linux-gnueabihf g++-arm-linux-gnueabihf
MRUBY_CONFIG=$PWD/example/arm.rb rake -C vendor/picoruby all
```

```sh
arm=$PWD/vendor/picoruby/build/mutation-arm/bin/picoruby
for vm in "$host" "unshare -n $host" "qemu-arm $arm"; do
  echo "== $vm"
  RUBY="$vm" $host example/run_tests.rb
done
```

`qemu-arm` is for Linux only. `unshare -n` takes the network away, and needs root here.

### Mutation testing in an environment

```sh
RUBY="qemu-arm $arm" $host -I $prism example/run_mutations.rb
RUBY="unshare -n $host" $host -I $prism example/run_mutations.rb
```

The mutants are found and judged on the host. Only the tests run in the environment.

### ESP32-S3 on QEMU

`qemu-system-xtensa` boots a whole firmware from a flash image. It takes no script and gives no exit status, and
the boot log is in its output, so it does not fit in `RUBY` by itself. A gate that boots a firmware with one fixed probe and
looks for a marker in the log, such as `lib/qemu_gate.rb` of stackchan-picoruby, does not fit for the same reasons.

`tools/esp32/qemu_vm` of [R2P2-dev-harness](https://github.com/minishibakobo/R2P2-dev-harness) puts the script into the
flash image, boots, and gives back the output and the exit status of the script. It fits as it is. Its firmware has no
picotest, so picotest goes in through two more variables (Linux x86_64):

```sh
git clone -q https://github.com/minishibakobo/R2P2-dev-harness vendor/R2P2-dev-harness
git -C vendor/R2P2-dev-harness checkout -q 3babfbe
git clone -q https://github.com/minishibakobo/picoruby-selfhost vendor/picoruby-selfhost
git -C vendor/picoruby-selfhost checkout -q 4084d74
rake -C vendor/R2P2-dev-harness esp32:qemu:setup
```

```sh
esp32="env PICO_PICOTEST=$PWD/vendor/picoruby/mrbgems/picoruby-picotest/mrblib \
  RUBYLIB=$PWD/vendor/picoruby-selfhost/lib/pico/shim \
  $PWD/vendor/R2P2-dev-harness/tools/esp32/qemu_vm"
RUBY=$esp32 $host example/run_tests.rb
RUBY=$esp32 JOBS=2 TIMEOUT=30 $host -I $prism example/run_mutations.rb
```

One QEMU uses two cores, and `qemu_vm` makes the others wait. The wait counts in `timeout`, so `jobs` is at most half of the cores.
It says nothing about the peripherals or the speed of a board.

## Development

The repository is a project of [`pico`](https://github.com/minishibakobo/picoruby-selfhost), as picoruby-picotest-parallel is.
The tests run the finder and the runner on PicoRuby 4.1.0 and on the CRuby in `.ruby-version`.
They need `pico` on `PATH`, and PicoRuby 4.1.0 installed as its README says. `pico.lock` has the versions of what `pico` gets.

```sh
bundle install
rake lint test
```

GitHub Actions runs the same on each pull request and each push to `main` (`.github/workflows/test.yml`).

## License

MIT (see `LICENSE`).
