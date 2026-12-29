require "prism"
require_relative "mutant" if RUBY_ENGINE == "ruby"

module Picotest
  # Finds where a source can be changed. It runs no tests, and the runner does not call it.
  class Mutants
    SWAPS = {
      :>= => ">", :> => ">=", :<= => "<", :< => "<=", :== => "!=", :!= => "==",
      :+ => "-", :- => "+", :* => "/", :/ => "*", :% => "*",
      :<< => ">>", :>> => "<<", :| => "&", :& => "|"
    }

    def self.find(source)
      result = Prism.parse(source)
      raise ArgumentError, "the source does not parse" unless result.success?
      finder = new(source)
      finder.visit(result.value)
      finder.mutants.uniq.select { |mutant| Prism.parse_success?(Mutant.apply(source, mutant)) }
    end

    attr_reader :mutants

    def initialize(source)
      @source = source
      @mutants = []
    end

    def visit(node)
      case node
      when Prism::CallNode then call(node)
      when Prism::IntegerNode then add(node.location, (node.value + 1).to_s)
      when Prism::TrueNode then add(node.location, "false")
      when Prism::FalseNode then add(node.location, "true")
      when Prism::AndNode then add(node.operator_loc, "||")
      when Prism::OrNode then add(node.operator_loc, "&&")
      when Prism::IfNode, Prism::UnlessNode then add(node.predicate.location, "!(#{node.predicate.slice})")
      when Prism::DefNode then statements(node.body)
      end
      node.compact_child_nodes.each { |child| visit(child) }
    end

    private

    def call(node)
      after = SWAPS[node.name]
      add(node.message_loc, after) if after && node.receiver && node.arguments && node.message_loc
    end

    # each statement of a method becomes nil, those of its own rescue, else and ensure too
    def statements(body)
      case body
      when Prism::StatementsNode
        body.body.each { |statement| add(statement.location, "nil") unless statement.slice == "nil" }
      when Prism::BeginNode, Prism::RescueNode, Prism::ElseNode, Prism::EnsureNode
        # not the class names and the variable of a rescue
        body.compact_child_nodes.each { |child| statements(child) }
      end
    end

    def add(location, after)
      @mutants << {
        line: location.start_line,
        offset: location.start_offset,
        before: @source.byteslice(location.start_offset, location.end_offset - location.start_offset),
        after: after
      }
    end
  end
end
