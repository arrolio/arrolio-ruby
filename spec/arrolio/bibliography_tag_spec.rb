# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Bibliography biblio-tag splitting' do
  let(:rules) do
    {
      'element_mapping' => {
        'p' => { 'content_type' => 'paragraph' }
      },
      'selectors' => {
        'bibliography_container' => 'bibliography',
        'bibliography_reference' => 'references',
        'bibliography_item' => 'bibitem',
        'biblio_tag' => 'biblio-tag',
        'biblio_formattedref' => 'formattedref',
        'paragraph' => 'p',
        'id_attribute' => 'id',
        'tab_inline' => 'tab'
      }
    }
  end

  let(:xml) do
    '<doc><bibliography><references><bibitem id="b1">' \
      '<biblio-tag>[1]<tab/>OIML V 1:2013, </biblio-tag>' \
      '<formattedref>International Vocabulary of Terms</formattedref>' \
      '</bibitem></references></bibliography></doc>'
  end

  it 'puts the label before the tab in the marker and the tag remainder before the title' do
    items = Arrolio::GenericAdapter.new(rules: rules).convert(xml).bibliography
    section = items.first
    expect(section.children.length).to eq(1)
    item = section.children.first
    expect(item.tag).to eq('[1]')
    expect(item.formattedref.text).to eq('OIML V 1:2013, International Vocabulary of Terms')
  end

  it 'keeps a tab-less tag as the whole label' do
    untabbed = '<doc><bibliography><references><bibitem id="b1">' \
               '<biblio-tag>[Smith2020]</biblio-tag>' \
               '<formattedref>Some Reference</formattedref>' \
               '</bibitem></references></bibliography></doc>'
    item = Arrolio::GenericAdapter.new(rules: rules).convert(untabbed).bibliography.first.children.first
    expect(item.tag).to eq('[Smith2020]')
    expect(item.formattedref.text).to eq('Some Reference')
  end
end
