require 'tmpdir'

RSpec.describe ReasonMeThis::WorkingCopy do
  subject(:copy) { described_class.new }

  let(:folder) { 'config/blueprints' }

  around { |example| Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } } }

  def write(files)
    files.each do |path, text|
      FileUtils.mkdir_p(File.join(folder, File.dirname(path)))
      File.write(File.join(folder, path), text)
    end
  end

  def ruby(examples = '') = "ReasonMeThis::Blueprint.define do\n  calculation(:rate) do\n    formula :fee, '6'\n    outputs :fee\n#{examples}  end\nend\n"

  it 'gives each version by its folder, with the number and the day its file is named for and the cases of that number' do
    write('hire/v10-2027-07-01.yml' => 'later', 'hire/v2-2026-07-01.yaml' => 'now', 'hire/v2.cases.yml' => 'cases', 'rates/v1.yml' => 'rates')

    expect(copy.blueprints).to eq([{name: 'hire', version: 2, effective_from: '2026-07-01', yaml: 'now', cases: 'cases'},
                                   {name: 'hire', version: 10, effective_from: '2027-07-01', yaml: 'later'}, {name: 'rates', version: 1, yaml: 'rates'}])
    expect([copy.include?('hire'), copy.include?('hire', '2'), copy.include?('hire', 3), copy.include?('fee')]).to eq([true, true, false, false])
  end

  it 'builds a Ruby one, with the examples it gives unless a cases file is named for it' do
    given = "    example 'one', facts: {}, expect: {fee: 6}\n"
    write('a/v1.rb' => ruby(given), 'b/v1.rb' => ruby(given), 'b/v1.cases.yml' => 'cases')

    expect(copy.blueprints.map { |blueprint| blueprint[:cases] }).to eq(["- name: one\n  facts: {}\n  expect:\n    fee: 6\n", 'cases'])
    expect(copy.blueprints.first[:yaml]).to start_with("calculations:\n  rate:\n")
  end

  it 'says so when there are none, or when a file is not named for a version, rather than leave one out' do
    expect { copy.blueprints }.to raise_error(ReasonMeThis::Unreadable, "there are no blueprints in #{folder}; one is #{folder}/NAME/v1.yml")
    %w[blueprint.yml v2-2027-7-1.yml 2027-07-01.yml].each do |file|
      write("hire/#{file}" => 'later')

      expect { copy.blueprints }.to raise_error(
        ReasonMeThis::Unreadable, "#{folder}/hire/#{file} should be named for its version and the day it takes effect, such as v1.yml or v2-2026-07-01.yml"
      )
      File.delete(File.join(folder, 'hire', file))
    end
  end
end
