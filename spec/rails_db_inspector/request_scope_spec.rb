# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe RequestScope do
    after { described_class.finish }

    it "gives each unit of work its own id" do
      ids = 2.times.map { described_class.start && described_class.current.id }

      expect(ids.uniq.size).to eq 2
    end

    it "labels the current scope and ignores labels outside of one" do
      described_class.label("Nowhere#index")
      expect(described_class.current).to be_nil

      described_class.start
      described_class.label("PostsController#index")
      expect(described_class.current.action).to eq "PostsController#index"
    end
  end

  RSpec.describe SourceLocator do
    def location(path, line)
      double(path: path, lineno: line)
    end

    it "returns the first application frame relative to the root" do
      frames = [ location("/gems/activerecord/base.rb", 1), location("/app/app/models/post.rb", 7), location("/app/app/x.rb", 9) ]

      expect(described_class.call(frames, root: "/app")).to eq "app/models/post.rb:7"
    end

    it "returns nil without an application frame or a root" do
      expect(described_class.call([ location("/app/vendor/x.rb", 1) ], root: "/app")).to be_nil
      expect(described_class.call([], root: nil)).to be_nil
    end
  end

  RSpec.describe SqlSubscriber do
    it "silences capture for the duration of the block, even when it raises" do
      expect { described_class.silence { expect(described_class).to be_silenced; raise "boom" } }.to raise_error("boom")
      expect(described_class).not_to be_silenced
    end
  end

  RSpec.describe DatabaseAdapter do
    it "maps adapter names to databases" do
      names = { "PostgreSQL" => :postgres, "PostGIS" => :postgres, "Mysql2" => :mysql, "Trilogy" => :mysql, "SQLite" => :sqlite, "Oracle" => :unknown }

      names.each { |name, family| expect(described_class.family(double(adapter_name: name))).to eq family }
    end
  end
end
