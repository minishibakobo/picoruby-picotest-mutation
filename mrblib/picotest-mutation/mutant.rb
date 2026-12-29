module Picotest
  # What the finder and the runner share. A mutant is { line:, offset:, before:, after: }; offset is in bytes.
  module Mutant
    def self.apply(source, mutant)
      from = mutant[:offset]
      size = mutant[:before].bytesize
      raise ArgumentError, "line #{mutant[:line]} is not #{mutant[:before]}" if source.byteslice(from, size) != mutant[:before]
      source.byteslice(0, from) + mutant[:after] + source.byteslice(from + size, source.bytesize - from - size)
    end
  end
end
