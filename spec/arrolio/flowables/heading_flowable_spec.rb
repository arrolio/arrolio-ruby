# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Flowables::HeadingFlowable do
  let(:style) do
    Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 11)
  end

  it 'renders number, padding gap and title as separate runs at the body size' do
    heading = described_class.new('Application of load', level: 3,
                                                         number: '3.2.1', style: style,
                                                         number_gap: 4 * 72.0 / 25.4)
    expect(heading.runs.map(&:text)[0..1]).to eq(['3.2.1', '    '])
    expect(heading.runs.last.text).to eq('Application of load')
    expect(heading.runs.map { |r| r.style.font_size }.uniq).to eq([11.0])
  end

  it 'omits the gap run when number_gap is zero' do
    heading = described_class.new('Introduction', level: 1, number: '1',
                                                  style: style, number_gap: 0.0)
    expect(heading.runs.map(&:text)).to eq(['1', 'Introduction'])
  end

  it 'emits only the title when the heading has no number' do
    heading = described_class.new('Foreword', level: 1, style: style)
    expect(heading.runs.map(&:text)).to eq(['Foreword'])
  end

  it 'exposes the heading structure role from its level' do
    heading = described_class.new('Scope', level: 2, number: '2', style: style)
    expect(heading.structure_role).to eq(:heading2)
  end
end
