# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Heading title whitespace normalization' do
  it 'normalizes unicode spaces around an em dash' do
    rules = {
      'element_mapping' => { 'clause' => { 'content_type' => 'section' }, 'p' => { 'content_type' => 'paragraph' } },
      'selectors' => { 'heading' => 'fmt-title', 'paragraph' => 'p', 'id_attribute' => 'id' }
    }
    adapter = Arrolio::GenericAdapter.new(rules: rules)
    thin = "\u2009"
    xml = '<metanorma><sections><clause><fmt-title depth="3"><span class="fmt-caption-label">' \
          '<semx element="autonum">5.6.3.1</semx></span><tab/>' \
          "<semx element=\"title\">Humidity error#{thin}\u2014#{thin}CH or unmarked load cells</semx>" \
          '</fmt-title><p>x</p></clause></sections></metanorma>'
    doc = adapter.convert(xml)
    expect(doc.sections.first.title).to eq('Humidity error — CH or unmarked load cells')
  end
end
