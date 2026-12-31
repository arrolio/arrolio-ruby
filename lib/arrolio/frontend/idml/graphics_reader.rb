# frozen_string_literal: true

module Arrolio
  module Frontend
    module Idml
      # Reads Resources/Graphic.xml swatches and gradients for Importer.
      module GraphicsReader
        private

        def parse_graphic_resources
          path = @graphic_path || 'Resources/Graphic.xml'
          return unless @entries.key?(path)

          root = parse_part(path)
          return unless root

          parse_swatches(root)
          parse_gradients(root)
        end

        def parse_swatches(root)
          descendants(root, 'Color').each do |element|
            name = element.attributes['Name'] || element.attributes['Self']
            next if name.to_s.empty?

            @swatches << Swatch.new(
              id: element.attributes['Self'], name: name,
              model: element.attributes['Model'],
              space: element.attributes['Space'],
              value: element.attributes['ColorValue']
            )
          end
        end

        def parse_gradients(root)
          descendants(root, 'Gradient').each do |element|
            stops = element.elements.filter_map do |child|
              next unless child.name == 'GradientStop'

              {
                'stop_color' => child.attributes['StopColor'],
                'location' => number_value(child.attributes['Location']),
                'midpoint' => number_value(child.attributes['Midpoint'])
              }
            end
            @gradients << Gradient.new(
              id: element.attributes['Self'], name: element.attributes['Name'],
              type: element.attributes['Type'], stops: stops
            )
          end
        end
      end
    end
  end
end
