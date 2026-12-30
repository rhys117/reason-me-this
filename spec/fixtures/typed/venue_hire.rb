# typed: strict

# Hiring a venue by the hour, with every kind of step. The rates are illustrative.
VENUE_HIRE = ReasonMeThis::Blueprint.define do
  table :periods, [{until: 7, period: 'late'}, {until: 18, period: 'daytime'}, {until: 21, period: 'evening'}, {period: 'late'}]
  table :rates, columns: [:period, :hourly], rows: [['daytime', 60], ['evening', 80], ['late', 100]]
  table :discounts, [{members: '>= 10', day: %w[sat sun], discount: 5}, {members: '>= 10', discount: 10}]

  function 'less(amount, percent)', 'ROUND(amount * (100 - percent) / 100, 2)'

  calculation :booking do
    description 'What a booking comes to, for all of its sessions.'
    inputs do
      list :sessions do
        time :from
        time :to
        string :room, default: 'hall'
      end
      list :breaks, default: []
      number :overtime_after, default: 480
      number :overtime_loading, default: BigDecimal('1.5')
      number :members, default: 0
      string :day, default: 'mon', one_of: %w[mon sat sun]
      string :usual_period, default: 'daytime', one_of: 'rates.period'
      boolean :deposit_paid, default: false
    end

    requires 'ALL(sessions, session, session.to > session.from)', say: 'a session must end after it starts'

    slice :pieces, over: :sessions, without: :breaks, at_hours: [0, 7, 18, 21],
                   after: {minutes: 'overtime_after', per: 'DATE(from)', tag: :overtime}
    step :priced, 'run piece over pieces', position: :place
    step :minutes, 'sum minutes of priced'
    step :cost, 'sum amount of priced'
    step :by_period, 'group priced by period, sum amount'
    step :discount, 'decide discount in discounts by members and day, first, default 0'
    rules :loyalty, pick: :highest, otherwise: 0 do
      rule :club, 'members >= 50', value: 15
      rule :group, 'members >= 20', value: 12
    end
    step :off, 'highest of discount and loyalty'
    step :total, 'less(cost, off)'
    step :deposit, 'ROUND(total * 0.2, 2)', when: 'NOT(deposit_paid)', else: 0
    step :instalments, 'repeat instalment', times: 3, position: :number, with: {total: 'total'}
    step :note, 'CONCAT("Booked for ", minutes, " minutes")'

    outputs :priced, :minutes, :by_period, :off, :total, :instalments
    output :deposit, :number
    event :long_booking, 'minutes > 600', data: [:minutes]
    ensures 'total <= cost'

    example 'a session that ends before it starts', refused: 'a session must end after it starts',
                                                    facts: {sessions: [{from: Time.new(2026, 11, 2, 16, 0, 0, '+11:00'),
                                                                        to: Time.new(2026, 11, 2, 15, 0, 0, '+11:00')}]}
  end

  calculation :piece do
    inputs do
      time :from
      number :minutes
      boolean :overtime
      number :overtime_loading
      number :place
    end

    step :hour, 'HOUR(from)'
    step :period, 'lookup period in periods, lowest until > hour'
    step :hourly, 'lookup hourly in rates by period'
    step :loading, 'IF(overtime, overtime_loading, 1)'
    step :amount, 'minutes / 60 * hourly * loading'

    outputs :from, :minutes, :period, :overtime, :amount
  end

  calculation :instalment do
    inputs do
      number :total
      number :number
    end

    step :due, 'ROUND(total / 3, 2)'
    outputs :number, :due
  end
end #: ReasonMeThis::Blueprint
