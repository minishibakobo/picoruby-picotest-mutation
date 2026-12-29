task default: %w[lint test]

desc "Run test/ on PicoRuby: the finder and the runner on the PicoRuby VM and on CRuby"
task :test do
  sh "pico", "test"
end

desc "Check the code that CRuby runs with RuboCop's Lint"
task :lint do
  sh "bundle", "exec", "rubocop", "Gemfile", "Rakefile", "mrbgem.rake", "mrblib"
end
