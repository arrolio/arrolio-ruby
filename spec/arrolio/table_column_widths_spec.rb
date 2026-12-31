# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Configured table column widths' do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }
  let(:layout_spec) { Arrolio::LayoutSpec::Loader.load(File.join(flavor_dir, 'layout_spec.yml')) }
  let(:base_rules) { YAML.safe_load_file(File.join(flavor_dir, 'flow_rules.yml')) }

  def table_flowable(id, rules)
    cell = ->(text) { Arrolio::Content::Table::Cell.new([Arrolio::Content::Paragraph.new([Arrolio::Content::InlineRun.new(text)])]) }
    table = Arrolio::Content::Table.new(
      header: [Arrolio::Content::Table::Row.new([cell.call('A'), cell.call('B')])],
      body: [Arrolio::Content::Table::Row.new([cell.call('1'), cell.call('2')])],
      id: id
    )
    section = Arrolio::Content::Section.new(
      title: 'Section', level: 1, children: [table],
      style_id: :section_body_1, title_style_id: :heading_1
    )
    document = Arrolio::Content::Document.new(metadata: { docidentifier: 'X' }, sections: [section])
    flows = Arrolio::GenericFlowBuilder.new(layout_spec: layout_spec, rules: rules).build(document)
    flows.find { |f| f.is_a?(Arrolio::Flowables::TableFlowable) }
  end

  it 'applies the configured weights for the table id' do
    rules = base_rules.merge('table' => (base_rules['table'] || {}).merge(
      'column_widths_by_id' => { 'table-x' => [1, 3] }
    ))
    flow = table_flowable('table-x', rules)
    expect(flow.table.column_widths).to eq([1.0, 3.0])
  end

  it 'leaves the table without configured widths when the id does not match' do
    rules = base_rules.merge('table' => (base_rules['table'] || {}).merge(
      'column_widths_by_id' => { 'table-x' => [1, 3] }
    ))
    flow = table_flowable('table-y', rules)
    expect(flow.table.column_widths).to be_nil
  end
end
