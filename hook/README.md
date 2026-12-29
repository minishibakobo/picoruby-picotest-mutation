# picotest-hook

A hook for Claude Code. Each time Claude Code changes a `.rb`, it runs the whole picotest of that gem in the background.
When all of it passes, it goes on with the mutation test, on the changed lines only.
It tells Claude about failures and about mutants that no test noticed. With nothing to tell, it is silent.

## What it needs

- A PicoRuby 4.1.0 built with picoruby-picotest-mutation. The tests run on this VM.
- CRuby, for the hook itself. It uses no gem. This was tried on 3.3.6 and 4.1.0.
- `ruby` on `PATH` must be that CRuby. The `bin` of an installed PicoRuby has a `ruby` too, which is PicoRuby: with that one first, the hook does not run.
- `git`, `timeout` and `pkill`

## Installation

The `conf.gem` line in the [README of the repository](../README.md#installation) clones the whole repository, and this directory with it.
Point `~/.claude/settings.json`, or `.claude/settings.local.json` of a project, at that clone.
`/path/to/picoruby` is the directory where you built PicoRuby, in both places:

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Edit|Write|Bash",
        "hooks": [
          {
            "type": "command",
            "command": "PICOTEST_HOOK_VM=/path/to/picoruby/build/host/bin/picoruby /path/to/picoruby/build/repos/host/picoruby-picotest-mutation/hook/exe/picotest-hook",
            "asyncRewake": true,
            "timeout": 600
          }
        ]
      }
    ]
  }
}
```

`host` in both paths is the name of the build. With `picoruby` on `PATH`, `PICOTEST_HOOK_VM` is not needed.
When `build/repos` is deleted, the hook is gone until the next build.

## Which gem, and which sources

From the changed file upward, the first directory with a `*_test.rb` in its `test/` is the gem. The search ends at the root of the git repository.
When there is none, the hook does nothing. As in picotest, a `*_test.rb` in a directory below `test/`, such as `test/device/`, does not count.
The sources that are loaded before the tests are `mrblib/**/*.rb`. Without an `mrblib/`, `test/heater_test.rb` takes `heater.rb`.

If yours are elsewhere, put a `.picotest-hook.yml` in that directory. Every line is optional:

```yaml
load_files: [heater.rb]
jobs: 3      # VMs at the same time. The default is the number of cores minus 1
timeout: 5   # seconds for one test class. Loading the sources and the tests to find the classes has no limit
budget: 300  # seconds after which no more mutants are started
```

## What to know

- **The changed lines** are those of `git diff HEAD`, or all lines of a file that git does not know. Lines that are committed are not looked at any more.
  A change of a test alone runs the mutants of the source lines that are not committed yet.
- **Edits in a row**: a new run ends the one before it, which then tells nothing.
- **The same survivor** is told once in a session, also when its line has moved. If a change of the tests leaves it, it is told once more.
- **The same failure** is told up to three times in a row. After a pass or another failure, it is told again.
- **Bash** does not say what it wrote. After each command, the gems with a `.rb` that differs in git are compared with their last run, and run when they differ.
  A command that changes a file and commits it too is missed, and so is what a background command writes later.
- **C code** is not built again. Build the VM yourself.
- When two sessions change the same gem at the same time, only the later one gets the result.
- The tests must run with picotest and the sources alone. The tests of this repository need `pico`, so the hook does not fit here.
- `~/.cache/picotest-hook/<gem>/log.jsonl` has the result and the time of each run, the silent ones too.

## Test

`rake test` at the root of the repository runs this too. It needs the VM of "Run the example" in the README there, or one in `PICOTEST_HOOK_VM`:

```sh
ruby hook/test/hook_test.rb
```

`SHOW=1` prints what Claude would get, and the time.
