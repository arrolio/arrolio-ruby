# frozen_string_literal: true

# Arrolio::Flowables — concrete Flowable subclasses.
module Arrolio
  module Flowables
    autoload :TextFlowable, 'arrolio/flowables/text_flowable'
    autoload :Spacer, 'arrolio/flowables/spacer'
    autoload :PageBreak, 'arrolio/flowables/page_break'
    autoload :HeadingFlowable, 'arrolio/flowables/heading_flowable'
    autoload :PageSequenceStart, 'arrolio/flowables/page_sequence_start'
    autoload :ListFlowable, 'arrolio/flowables/list_flowable'
    autoload :NoteFlowable, 'arrolio/flowables/note_flowable'
    autoload :FigureFlowable, 'arrolio/flowables/figure_flowable'
    autoload :GroupFlowable, 'arrolio/flowables/group_flowable'
    autoload :ImageFlowable, 'arrolio/flowables/image_flowable'
    autoload :TocLineFlowable, 'arrolio/flowables/toc_line_flowable'
    autoload :TwoColumnBlock, 'arrolio/flowables/two_column_block'
    autoload :TableFlowable, 'arrolio/flowables/table_flowable'
    autoload :FootnoteMarkerFlowable, 'arrolio/flowables/footnote_marker_flowable'
    autoload :PositionedBlock, 'arrolio/flowables/positioned_block'
    autoload :PositionedImage, 'arrolio/flowables/positioned_image'
    autoload :RotatedText, 'arrolio/flowables/rotated_text'
    autoload :Rule, 'arrolio/flowables/rule'
    autoload :IndexTermFlowable, 'arrolio/flowables/index_term_flowable'
    autoload :IndexEntryFlowable, 'arrolio/flowables/index_entry_flowable'
    autoload :IndexSectionFlowable, 'arrolio/flowables/index_section_flowable'
    autoload :ShrinkToFitFlowable, 'arrolio/flowables/shrink_to_fit_flowable'
    autoload :VerticalTextFlowable, 'arrolio/flowables/vertical_text_flowable'
    autoload :FloatFlowable, 'arrolio/flowables/float_flowable'
    autoload :MultiColumnBlock, 'arrolio/flowables/multi_column_block'
    autoload :FormulaFlowable, 'arrolio/flowables/formula_flowable'
  end
end
