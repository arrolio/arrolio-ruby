# frozen_string_literal: true

module Arrolio
  module Harness
    autoload :PdfDiff, 'arrolio/harness/pdf_diff'
    autoload :TextDiff, 'arrolio/harness/text_diff'
    autoload :TextExtractor, 'arrolio/harness/text_extractor'
    autoload :PixelDiff, 'arrolio/harness/pixel_diff'
    autoload :LayoutJsonDiff, 'arrolio/harness/layout_json_diff'
    autoload :Parity, 'arrolio/harness/parity'
    autoload :Benchmark100, 'arrolio/harness/benchmark_100'
    autoload :CrossRuntime, 'arrolio/harness/cross_runtime'
  end
end
