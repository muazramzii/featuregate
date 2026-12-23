module Analytics
  # Reporting windows. Counters are hourly, so longer windows roll up by day.
  Range = Data.define(:key, :label, :unit, :size) do
    def starts_at(now = Time.current)
      now = now.utc
      unit == :hour ? now.beginning_of_hour - (size - 1).hours : now.beginning_of_day - (size - 1).days
    end

    def slots(now = Time.current)
      first = starts_at(now)
      Array.new(size) { |index| first + index.public_send(unit) }
    end

    # Where a moment lies in the window: 1.5 is the middle of the second slot.
    def position_of(time, now = Time.current)
      (time - starts_at(now)) / 1.public_send(unit)
    end

    def label_for(time) = time.utc.strftime(unit == :hour ? "%H:%M" : "%-d %b")
  end

  Range::ALL = [
    Range.new(key: "24h", label: "Last 24 hours", unit: :hour, size: 24),
    Range.new(key: "7d", label: "Last 7 days", unit: :day, size: 7),
    Range.new(key: "30d", label: "Last 30 days", unit: :day, size: 30)
  ].index_by(&:key).freeze

  def Range.find(key) = Range::ALL.fetch(key.to_s) { Range::ALL.fetch("24h") }
end
