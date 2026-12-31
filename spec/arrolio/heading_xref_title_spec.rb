# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Heading title xref display' do
  it 'includes the formatted xref display in the heading title without duplicating the source xref' do
    rules = {
      'element_mapping' => { 'clause' => { 'content_type' => 'section' }, 'p' => { 'content_type' => 'paragraph' } },
      'selectors' => { 'heading' => 'fmt-title', 'paragraph' => 'p', 'id_attribute' => 'id' }
    }
    adapter = Arrolio::GenericAdapter.new(rules: rules)
    xml = '<metanorma><sections><clause><fmt-title>' \
          '<span class="fmt-caption-label">' \
          '<semx element="autonum">5</semx><span class="fmt-autonum-delim">.</span>' \
          '<semx element="autonum">2</semx><span class="fmt-autonum-delim">.</span>' \
          '<semx element="autonum">1</semx></span>' \
          '<semx element="title">Minimum load (see <xref target="sec-3.5.12"/>' \
          '<semx element="xref" source="x"><fmt-xref target="sec-3.5.12">' \
          '<span class="citesec"><semx element="autonum">3</semx>' \
          '<span class="fmt-autonum-delim">.</span><semx element="autonum">5</semx>' \
          '<span class="fmt-autonum-delim">.</span><semx element="autonum">12</semx>' \
          '</span></fmt-xref></semx>)</semx></fmt-title>' \
          '<p>x</p></clause></sections></metanorma>'
    doc = adapter.convert(xml)
    expect(doc.sections.first.title).to eq('Minimum load (see 3.5.12)')
    expect(doc.sections.first.number).to eq('5.2.1')
  end
end
