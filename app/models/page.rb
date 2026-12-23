# Bounded offset pagination. One extra row is fetched to know whether another
# page exists, which avoids counting large tables.
class Page
  SIZE = 25
  MAX_NUMBER = 1_000

  attr_reader :number

  def initialize(scope, number:, size: SIZE)
    @number = number.clamp(1, MAX_NUMBER)
    @size = size
    @rows = scope.limit(size + 1).offset((@number - 1) * size).to_a
  end

  def records = @rows.first(@size)

  def previous = (number - 1 if number > 1)

  def next = (number + 1 if @rows.size > @size && number < MAX_NUMBER)

  def any? = @rows.any?

  def multiple? = !previous.nil? || !self.next.nil?
end
