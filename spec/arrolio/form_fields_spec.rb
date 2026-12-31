# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe 'Interactive PDF form fields' do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }
  let(:xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Form test</title>
          <docidentifier>FORM 1</docidentifier>
          <edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
              <span class="fmt-caption-delim"><tab/></span>
              <semx element="title">Form</semx>
            </fmt-title>
            <p>Please fill in the form.</p>
            <form-field type="text" name="full_name" value="Alice" page="1" x="72" y="700" width="200" height="20"/>
            <form-field type="checkbox" name="agree" checked="true" page="1" x="72" y="670" width="12" height="12"/>
            <form-field type="choice" name="colour" options="red,green,blue" value="green" page="1" x="72" y="640" width="100" height="20"/>
            <form-field type="radio" name="size" value="small" checked="true" page="1" x="72" y="610" width="12" height="12"/>
            <form-field type="radio" name="size" value="large" page="1" x="100" y="610" width="12" height="12"/>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  def render_pdf
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(xml, io: io, flavor_dir: flavor_dir)
    Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
  end

  it 'extracts form fields from XML into the document' do
    pipeline = Arrolio::ConfigDrivenPipeline.new(flavor_dir: flavor_dir)
    doc = pipeline.parse(xml)
    expect(doc.form_fields.map(&:name)).to eq(['full_name', 'agree', 'colour', 'size', 'size'])
    text = doc.form_fields.first
    expect(text).to be_text
    expect(text.value).to eq('Alice')
    choice = doc.form_fields.find(&:choice?)
    expect(choice.options).to eq(['red', 'green', 'blue'])
    expect(doc.form_fields.select(&:radio?).map(&:value)).to eq(['small', 'large'])
    expect(doc.form_fields.select(&:radio?).map(&:checked)).to eq([true, nil])
  end

  it 'renders text, checkbox, choice and grouped radio widgets into AcroForm' do
    doc = render_pdf
    expect(doc.form.count).to eq(4) # text, checkbox, choice + one radio group
    expect(doc.form.field_names).to include('full_name', 'agree', 'colour', 'size')
    expect(doc.form.get_value('full_name')).to eq('Alice')
    expect(doc.form.get_value('colour')).to eq('green')
    widgets = doc.annotations.each_widget.to_a
    expect(widgets.length).to be >= 5
    expect(widgets.map { |w| w.value[:Rect] }).to include([72.0, 700.0, 272.0, 720.0])
    radio_parent = doc.form.find('size')
    expect(Array(radio_parent.value[:Kids]).length).to eq(2)
  end

  it 'rejects malformed form-field markup with a typed error' do
    bad = xml.sub('width="200"', 'width="0"')
    expect do
      Arrolio::ConfigDrivenPipeline.new(flavor_dir: flavor_dir).parse(bad)
    end.to raise_error(Arrolio::ContentError, /width must be positive/)
  end
end
