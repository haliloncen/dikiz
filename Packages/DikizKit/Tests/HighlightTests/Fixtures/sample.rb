# Synthetic Ruby.
module Greet
  class Hello
    attr_reader :name

    def initialize(name)
      @name = name
    end

    def to_s
      "Hello, #{name}!"
    end
  end
end

puts Greet::Hello.new("World")
