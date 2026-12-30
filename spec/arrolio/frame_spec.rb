# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Frame do
  it 'reserve! shrinks the remaining height without moving the cursor' do
    frame = described_class.new(x: 0, y: 0, width: 100, height: 200)
    frame.consume!(50)
    frame.reserve!(60)
    expect(frame.remaining_height).to eq(90)
    expect(frame.cursor_y).to eq(150)
    expect(frame.reserved).to eq(60)
  end

  it 'reserve! ignores non-positive heights' do
    frame = described_class.new(x: 0, y: 0, width: 100, height: 200)
    frame.reserve!(0)
    frame.reserve!(-5)
    expect(frame.reserved).to eq(0)
    expect(frame.remaining_height).to eq(200)
  end

  it 'a reserved frame reports full once the cursor reaches the reserved area' do
    frame = described_class.new(x: 0, y: 0, width: 100, height: 200)
    frame.reserve!(150)
    frame.consume!(50)
    expect(frame.full?).to be(true)
  end
end
