# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Formatted stem inline collection' do
  let(:rules) do
    {
      'element_mapping' => {
        'clause' => { 'content_type' => 'section' },
        'p' => { 'content_type' => 'paragraph' },
        'table' => { 'content_type' => 'table' }
      },
      'skip_metadata_elements' => ['asciimath'],
      'selectors' => {
        'paragraph' => 'p',
        'stem' => 'stem',
        'stem_formatted' => 'fmt-stem',
        'math' => 'math',
        'table_row' => 'tr',
        'table_cell' => ['td', 'th'],
        'table_header' => 'thead',
        'table_body' => 'tbody',
        'figure_caption' => 'fmt-name',
        'figure_caption_fallback' => 'name',
        'id_attribute' => 'id'
      }
    }
  end

  let(:adapter) { Arrolio::GenericAdapter.new(rules: rules) }

  it 'renders the plain text of a numeric stem with no MathML copy' do
    xml = <<~XML
      <metanorma><sections><clause><p>Value <fmt-stem type="MathML"><semx element="stem" source="s1">50 000<asciimath>50000</asciimath></semx></fmt-stem> units</p></clause></sections></metanorma>
    XML
    para = adapter.convert(xml).sections.first.children.first
    expect(para.text).to eq('Value 50 000 units')
  end

  it 'recovers numeric stem cells in tables' do
    cell = '<fmt-stem type="MathML"><semx element="stem" source="s1">50 000' \
           '<asciimath>50000</asciimath></semx></fmt-stem>'
    xml = <<~XML
      <metanorma><sections><clause><table><tbody><tr>
        <td>Lower limit</td><td>#{cell}</td>
      </tr></tbody></table></clause></sections></metanorma>
    XML
    table = adapter.convert(xml).sections.first.children.first
    expect(table).to be_a(Arrolio::Content::Table)
    expect(table.body.first.cells.map(&:text)).to eq(['Lower limit', '50 000'])
  end

  it 'still extracts MathML when the formatted stem carries it inside semx' do
    xml = <<~XML
      <metanorma><sections><clause><p>factor <fmt-stem type="MathML"><semx element="stem" source="s1"><math><mstyle><msub><mi>p</mi><mtext>LC</mtext></msub></mstyle></math><asciimath>p_("LC")</asciimath></semx></fmt-stem></p></clause></sections></metanorma>
    XML
    para = adapter.convert(xml).sections.first.children.first
    expect(para.text).to include('p')
    expect(para.inline_runs.any?(&:subscript?)).to be(true)
    expect(para.inline_runs.any?(&:math?)).to be(true)
    expect(para.text).not_to include('asciimath')
  end
end
