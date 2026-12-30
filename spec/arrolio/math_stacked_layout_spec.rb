# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

# Stacked MathML layout end to end (TODO 90): a fraction renders numerator
# over denominator with a rule between them (narrower part centred), a
# radical renders a vector radical sign and a vinculum over the radicand,
# and the line takes the taller math slot.
RSpec.describe 'stacked MathML layout' do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }

  def document_xml(math_body)
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Math</title>
          <docidentifier>T 1</docidentifier>
          <edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1"><span class="fmt-caption-label"><semx element="autonum">1</semx></span><span class="fmt-caption-delim"><tab/></span><semx element="title">Introduction</semx></fmt-title>
            <p>Value <stem><math xmlns="http://www.w3.org/1998/Math/MathML">#{math_body}</math></stem> end.</p>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  def psm_runs(xml)
    psm = Arrolio::ConfigDrivenPipeline.layout_psm(xml, flavor_dir: flavor_dir)
    psm.pages.flat_map(&:regions).flat_map(&:items).flat_map(&:lines).flat_map(&:items)
  end

  def pdf_content(xml)
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(xml, io: io, flavor_dir: flavor_dir)
    document = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
    document.pages.map(&:decoded_content).join("\n")
  end

  it 'places the numerator above and the denominator below the baseline in the PSM' do
    runs = psm_runs(document_xml('<mfrac><mn>1</mn><mn>2</mn></mfrac>'))
    numerator = runs.find { |run| run.text == '1' && run.font_size < 11.0 }
    denominator = runs.find { |run| run.text == '2' }
    expect(numerator).not_to be_nil
    expect(denominator).not_to be_nil
    expect(numerator.offsets.first.y).to be < 0 # PSM y grows downward
    expect(denominator.offsets.first.y).to be > 0
    expect(numerator.font_size).to be < 11.0
    expect(denominator.font_size).to be < 11.0
  end

  it 'draws the fraction bar between the parts and centres the narrower part' do
    content = pdf_content(document_xml('<mfrac><mn>1</mn><mn>1234</mn></mfrac>'))
    text_matrices = content.scan(%r{1 0 0 1 ([\d.]+) ([\d.]+) Tm\n(?:/[^\n]*\n)*\(([^)]*)\) Tj})
                       .map { |x, y, text| [text, x.to_f, y.to_f] }
    one = text_matrices.select { |text, x, _| text == '1' && x.to_f > 80.0 }
                        .max_by { |_, _, y| y }
    many = text_matrices.find { |text, _, _| text == '1234' }
    expect(one[2]).to be > many[2] # numerator baseline above the denominator
    expect(one[1]).to be > many[1] # the narrower numerator is centred

    stroke_lines = content.scan(/([\d.]+) ([\d.]+) m\n([\d.]+) ([\d.]+) l\n(?:[\d.]+ w\n)?S/)
    bars = stroke_lines.select do |x1, y1, x2, y2|
      (y1.to_f - y2.to_f).abs < 0.01 && (x2.to_f - x1.to_f) > 5
    end
    bar = bars.find { |_x1, y1, _x2, _y2| y1.to_f > many[2] && y1.to_f < one[2] }
    expect(bar).not_to be_nil
  end

  it 'draws a vector radical sign and the vinculum over the radicand' do
    content = pdf_content(document_xml('<msqrt><mi>x</mi></msqrt>'))
    # three strokes of the radical + the vinculum
    expect(content.scan(" l\nS\n").size).to be >= 1
    expect(content).not_to include('(?) Tj')
    expect(content).to include('(x) Tj')
  end

  it 'keeps the sub/superscript shift and scale through the greedy line breaker' do
    runs = psm_runs(document_xml('<msub><mi>E</mi><mtext>min</mtext></msub>'))
    sub = runs.find { |run| run.text == 'min' }
    expect(sub.offsets.first.y).to be > 0
    expect(sub.font_size).to be < 11.0
  end

  it 'gives a stacked-fraction line the taller math slot' do
    def line_height_of(math_body)
      xml = document_xml(math_body)
      psm = Arrolio::ConfigDrivenPipeline.layout_psm(xml, flavor_dir: flavor_dir)
      line = psm.pages.flat_map(&:regions).flat_map(&:items).flat_map(&:lines)
                .find { |candidate| candidate.items.any? { |run| run.text.include?('Value') } }
      line.extent.height
    end

    plain = line_height_of('<mi>a</mi>')
    stacked = line_height_of('<mfrac><mn>1</mn><mn>2</mn></mfrac>')
    expect(stacked).to be > plain
  end
end
