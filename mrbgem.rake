MRuby::Gem::Specification.new('picoruby-picotest-mutation') do |spec|
  spec.license = 'MIT'
  spec.author  = 'bash0C7'
  spec.summary = 'Mutation testing on picotest'

  spec.add_dependency 'picoruby-picotest'
  # not in PicoRuby, so its place is here: a build config names this gem only
  spec.add_dependency 'picoruby-picotest-parallel', github: 'minishibakobo/picoruby-picotest-parallel',
                                                    checksum_hash: 'e97d993c6eeddac7a331f94a6a1be81803bca3a1'
  spec.add_dependency 'picoruby-prism'
end
