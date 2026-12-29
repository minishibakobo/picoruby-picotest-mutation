MRuby::Gem::Specification.new('picoruby-picotest-mutation') do |spec|
  spec.license = 'MIT'
  spec.author  = 'bash0C7'
  spec.summary = 'Mutation testing on picotest'

  spec.add_dependency 'picoruby-picotest'
  spec.add_dependency 'picoruby-picotest-parallel'
  spec.add_dependency 'picoruby-prism'
end
