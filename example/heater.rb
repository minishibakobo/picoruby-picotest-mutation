class Heater
  def initialize(limit)
    @limit = limit
  end

  def hot?(celsius)
    celsius >= @limit
  end

  # how many steps of 5 degrees cool it down to the limit
  def steps(celsius)
    count = 0
    while hot?(celsius)
      celsius = celsius - 5
      count += 1
    end
    count
  end
end
