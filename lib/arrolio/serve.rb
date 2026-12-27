# frozen_string_literal: true

module Arrolio
  # Live preview server: re-renders a document when the input XML or the
  # flavor directory changes and serves the PDF, the PSM `layout.json` and an
  # SVG viewer whose boxes link to the PSM nodes (see Serve::Server).
  module Serve
    autoload :PageSvg, 'arrolio/serve/page_svg'
    autoload :Server, 'arrolio/serve/server'
  end
end
