class HeaterTest < Picotest::Test
  def setup
    @heater = Heater.new(40)
  end

  def test_hot
    assert_true(@heater.hot?(50))
    assert_false(@heater.hot?(30))
  end

  def test_steps
    assert_equal(3, @heater.steps(52))
  end
end
