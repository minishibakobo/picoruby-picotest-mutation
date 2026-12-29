task default: %w[lint test]

desc "Run test/ on PicoRuby: the finder and the runner on the PicoRuby VM and on CRuby. Then the tests of hook/ on CRuby"
task :test do
  sh "pico", "test"
  sh "ruby", "hook/test/hook_test.rb"
end

desc "Check the code that CRuby runs with RuboCop's Lint"
task :lint do
  sh "bundle", "exec", "rubocop", "Gemfile", "Rakefile", "mrbgem.rake", "mrblib", "hook"
end
