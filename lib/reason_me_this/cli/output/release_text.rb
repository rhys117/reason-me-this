module ReasonMeThis
  class CLI
    module Output
      # What Text says of a plan and of what was applied.
      module ReleaseText
        MARKS = {'new' => '+', 'restore' => '+', 'examples' => '~', 'live' => '~', 'edited' => '~', 'retire' => '-', 'same' => '='}.freeze
        SAID = {'examples' => 'has other examples', 'edited' => 'is not what was published', 'retire' => 'is not in the code, so it is retired',
                'restore' => 'is back in the code, so it is brought back', 'live' => 'runs again, in place of the one made live by hand',
                'same' => 'is the same'}.freeze
        COUNTED = {'new' => 'new', 'examples' => 'with other examples', 'retire' => 'to retire', 'restore' => 'to bring back', 'live' => 'to make live'}.freeze
        DONE = {'examples' => 'Replaced the examples of', 'retire' => 'Retired', 'restore' => 'Brought back', 'live' => 'Made live'}.freeze

        private

        def plan(answer)
          remarkable = answer[:changes].reject { |change| unremarkable?(change) }
          [*remarkable.flat_map { |change| planned(change) }, *broken_by(answer), '', *verdict(answer)].join("\n").lstrip
        end

        # Every version the code has ever held is in the plan, and most are as they were.
        def unremarkable?(change) = change[:action] == 'same' && change[:notes].empty?

        def applied(answer)
          done = answer[:published].map { |version| tick("Published #{called(version)}#{starting(version)}") } +
                 answer[:changes].filter_map { |change| DONE[change[:action]]&.then { |verb| tick("#{verb} #{called(change)}") } }
          [*(done.empty? ? verdict(answer) : done), *broken_by(answer)].join("\n")
        end

        def called(version) = "#{version[:name]} v#{version[:version]}"

        def starting(version) = version[:effective_from] && " from #{version[:effective_from]}"

        def verdict(answer)
          return [cross('Cannot be applied'), *answer[:refusals].map { |refusal| "  • #{refusal}" }] if answer[:blocked]

          counts = answer[:changes].map { |change| change[:action] }.tally.slice(*COUNTED.keys)
          return [tick('Nothing to publish: the service has what the code has')] if counts.empty?

          [tick(counts.map { |action, count| "#{count} #{COUNTED[action]}" }.join(', '))]
        end

        def planned(change)
          ["#{MARKS[change[:action]]} #{bold(called(change))} #{outcome(change)}", *details(change).map { |line| "    #{line}" }]
        end

        def outcome(change)
          SAID.fetch(change[:action]) { "is new#{starting(change)}#{", in place of v#{change[:replaces]}" if change[:replaces]}" }
        end

        def details(change)
          warned = [*Array(change[:callers]).map { |caller| "callers: #{caller}" }, *change[:by_hand], *change[:notes]]
          [*Array(change[:written]).map { |written| rewritten(written) }, *answered(change[:answers]), *proof(change), *warned.map { |warning| "! #{warning}" }]
        end

        def rewritten(written)
          at, was, now = written.values_at(:at, :was, :now)
          return "#{at}: #{written.key?(:now) ? "added #{inline(now)}" : 'removed'}" unless written.key?(:was) && written.key?(:now)

          "#{at}: #{inline(was)} is now #{inline(now)}"
        end

        def answered(answers)
          return [] if answers.nil? || answers[:differing].zero?

          examples = answers[:examples].first(3).map { |example| "  with #{inline(example[:facts])}: #{inline(example[:was])} is now #{inline(example[:now])}" }
          ["answers differently on #{answers[:differing]} of the #{answers[:tried]} sets of facts it was tried on, such as", *examples]
        end

        def inline(value) = value.is_a?(String) ? value : JSON.generate(value)

        def proof(change)
          return [] unless change.key?(:problems)
          return change[:problems].map { |problem| cross(problem) } if change[:problems].any?

          examples = change[:passed] + change[:failed]
          return ['it has no examples'] if examples.zero?

          ["#{change[:passed]} of #{examples} #{examples == 1 ? 'example passes' : 'examples pass'}", *failures(change)]
        end

        def broken_by(answer) = answer[:breaks].flat_map { |broken| ['', "! #{broken[:problem]}", *failures(broken)] }

        def failures(report) = report[:failures].flat_map { |result| failed_case(result).drop(1) }
      end
    end
  end
end
