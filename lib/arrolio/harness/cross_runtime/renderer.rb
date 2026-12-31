# frozen_string_literal: true

require 'digest'
require 'stringio'

module Arrolio
  module Harness
    module CrossRuntime
      # Canonical PSM, PPS and PDF artifacts for one corpus case.
      Artifacts = Struct.new(:name, :psm, :pps, :pdf, keyword_init: true) do
        def psm_sha256 = Digest::SHA256.hexdigest(psm.to_s)
        def pps_sha256 = Digest::SHA256.hexdigest(pps.to_s)
        def pdf_sha256 = Digest::SHA256.hexdigest(pdf.to_s)

        def digests
          {
            'layout.json' => psm_sha256,
            'page-1.pps.json' => pps_sha256,
            'document.pdf' => pdf_sha256
          }
        end
      end

      # Ruby reference renderer for the cross-runtime corpus: pure
      # pipeline for flavor XML, CHAM compilation for annotation cases and
      # IDML import for IDML cases.
      class Renderer
        attr_reader :root

        def initialize(root:)
          @root = File.expand_path(root)
        end

        def render_case(case_record)
          case case_record.kind
          when 'flavor_xml' then render_flavor_xml(case_record)
          when 'cham' then render_cham(case_record)
          when 'idml' then render_idml(case_record)
          else
            raise CrossRuntimeError, "unsupported corpus case kind #{case_record.kind.inspect}"
          end
        end

        def render_all(corpus)
          corpus.cases.to_h do |case_record|
            [case_record.name, render_case(case_record)]
          end
        end

        private

        def render_flavor_xml(case_record)
          xml = File.read(case_record.xml)
          metadata = case_record.metadata
          psm = Arrolio::ConfigDrivenPipeline.layout_psm(
            xml, flavor_dir: case_record.flavor, metadata: metadata
          )
          pdf = render_pdf_with_pipeline(xml, case_record.flavor,
                                         case_record.logo_path, metadata)
          Artifacts.new(
            name: case_record.name,
            psm: canonical_psm(psm),
            pps: canonical_pps(psm),
            pdf: pdf
          )
        end

        def render_pdf_with_pipeline(xml, flavor_dir, logo_path, metadata)
          io = StringIO.new
          if logo_path
            pipeline = Arrolio::ConfigDrivenPipeline.new(
              flavor_dir: flavor_dir, logo_path: logo_path
            )
            pipeline.render(xml, io: io, metadata: metadata)
          else
            Arrolio::ConfigDrivenPipeline.render(
              xml, io: io, flavor_dir: flavor_dir, metadata: metadata
            )
          end
          io.string.b
        end

        def render_cham(case_record)
          flavor_dir = case_record.flavor
          pipeline = Arrolio::ConfigDrivenPipeline.new(flavor_dir: flavor_dir)
          base_document = pipeline.parse(File.read(case_record.base_xml))
          compiled = Arrolio::Frontend::Cham.compile(
            base_document, File.read(case_record.cham)
          )
          document = compiled.document
          metadata = case_record.metadata
          psm = Arrolio::ConfigDrivenPipeline.layout_psm(
            document, flavor_dir: flavor_dir, metadata: metadata
          )
          io = StringIO.new
          pipeline.render(document, io: io, metadata: metadata)
          Artifacts.new(
            name: case_record.name,
            psm: canonical_psm(psm),
            pps: canonical_pps(psm),
            pdf: io.string.b
          )
        end

        def render_idml(case_record)
          result = Arrolio::Frontend::Idml.import(File.binread(case_record.package))
          layout = result.layout_spec
          document = result.document
          flowables = idml_flowables(document, layout)
          engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                              flowables: flowables,
                                              annotations: document.annotations)
          pages = engine.layout
          info = { title: document.title || 'IDML cross-runtime', lang: 'en' }
          psm = Arrolio::Psm::Emitter.emit(pages, document: info,
                                                  layout_spec: layout)
          io = StringIO.new
          Arrolio::Renderer::Pdf.new.render(
            pages, io: io, layout_spec: layout, context: engine.context,
                   metadata: info
          )
          Artifacts.new(
            name: case_record.name,
            psm: canonical_psm(psm),
            pps: canonical_pps(psm),
            pdf: io.string.b
          )
        end

        def idml_flowables(document, layout)
          flowables = []
          document.sections.each do |section|
            append_idml_section(section, layout, flowables)
          end
          flowables
        end

        def append_idml_section(section, layout, flowables)
          if section.title
            style = layout.styles.resolve(section.title_style_id)
            flowables << Arrolio::Flowables::HeadingFlowable.new(
              section.title, level: section.level, id: section.id, style: style
            )
          end
          section.children.each do |child|
            append_idml_child(child, layout, flowables)
          end
        end

        def append_idml_child(child, layout, flowables)
          case child
          when Arrolio::Content::Paragraph
            style = layout.styles.resolve(child.style_id)
            runs = child.inline_runs.map do |run|
              Arrolio::InlineRun.new(run.text, style: run.style)
            end
            flowables << Arrolio::Flowables::TextFlowable.new(
              runs, style: style, anchor_id: child.id
            )
          when Arrolio::Content::Section
            append_idml_section(child, layout, flowables)
          when Arrolio::Content::Table
            style = layout.styles.resolve(child.style_id)
            flowables << Arrolio::Flowables::TableFlowable.new(child, style: style)
          end
        end

        def canonical_psm(psm)
          Arrolio::Harness::LayoutJsonDiff.canonical_json(
            Arrolio::Psm::Serializer.to_h(psm)
          )
        end

        def canonical_pps(psm)
          presentation = Arrolio::Pps::Lowering.lower_document(psm).first
          return nil if presentation.nil?

          Arrolio::Harness::LayoutJsonDiff.canonical_json(
            Arrolio::Pps::Serializer.to_h(presentation)
          )
        end
      end
    end
  end
end
