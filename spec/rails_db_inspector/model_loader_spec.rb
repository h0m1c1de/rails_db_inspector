# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "zeitwerk"

module RailsDbInspector
  RSpec.describe ModelLoader do
    describe ".load!" do
      let(:root) { Pathname(Dir.mktmpdir("rdi_models")) }
      let(:loader) { Zeitwerk::Loader.new }
      let(:application) { double("application", eager_load!: nil) }

      before do
        stub_const("Rails", double("Rails", autoloaders: double("autoloaders", main: loader), application: application))
        allow(described_class).to receive(:concrete_models).and_return([ :a_model ])
      end

      after do
        loader.unload
        loader.unregister
        root.rmtree
      end

      def autoload(files)
        files.each { |path, body| root.join(path).tap { |file| file.dirname.mkpath }.write(body) }
        files.keys.map { |path| root.join(path[%r{\A.*?models}]) }.uniq.each { |dir| loader.push_dir(dir) }
        loader.setup
      end

      it "leaves the application's constants intact when a namespace sorts after its contents" do
        autoload(
          "app/models/rdi_issue/draft.rb" => "class RdiIssue; module Draft; end; end",
          "app/models/rdi_issue.rb" => "class RdiIssue < Struct.new(:id); include Draft; end"
        )

        described_class.load!

        expect(RdiIssue.superclass.superclass).to eq Struct
        expect { loader.eager_load }.not_to raise_error
      end

      it "loads every models directory, and gets past files that are broken" do
        autoload(
          "app/models/rdi_a_syntax_error.rb" => "class RdiASyntaxError; def",
          "app/models/rdi_b_raises.rb" => "raise 'broken'",
          "app/models/rdi_c_misnamed.rb" => "RdiSomethingElse = 1",
          "packs/billing/app/models/rdi_z_invoice.rb" => "class RdiZInvoice; end"
        )

        described_class.load!

        expect(Object.autoload?(:RdiZInvoice)).to be_nil
        expect(Object.const_defined?(:RdiZInvoice)).to be true
      end

      it "falls back to a full eager load when there are no models directories" do
        autoload({})
        allow(described_class).to receive(:concrete_models).and_return([])

        described_class.load!

        expect(application).to have_received(:eager_load!)
      end
    end

    describe ".application_model?" do
      it "tells the application's classes from those of gems" do
        expect(described_class.application_model?(Audit)).to be true
        expect(described_class.application_model?(Rack::Request)).to be false
        expect(described_class.application_model?(Class.new)).to be true
      end
    end
  end
end
