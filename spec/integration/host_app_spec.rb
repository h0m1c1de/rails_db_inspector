# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "rake"
require "rack/test"
require "active_record/railtie"
require "active_job/railtie"

# Boots a complete Rails application around the engine and drives it over HTTP.
module HostApp
  ROOT = Pathname(Dir.mktmpdir("rdi_host"))
  FILES = {
    "config/database.yml" => <<~YAML,
      #{Rails.env}:
        adapter: sqlite3
        database: #{ROOT.join("test.sqlite3")}
    YAML
    "app/models/author.rb" => <<~RUBY,
      class Author < ActiveRecord::Base
        has_many :books
        validates :name, presence: true
      end
    RUBY
    "app/models/book.rb" => <<~RUBY,
      class Book < ActiveRecord::Base
        belongs_to :author
      end
    RUBY
    "app/models/novelist.rb" => "class Novelist < Author; end",
    "app/models/unloadable.rb" => "raise 'this file is broken'",
    "app/controllers/books_controller.rb" => <<~RUBY
      class BooksController < ActionController::Base
        def index
          render html: Book.all.map { |book| book.author.name }.join(", ")
        end
      end
    RUBY
  }.freeze

  def self.boot
    @boot ||= begin
      FILES.each { |path, body| ROOT.join(path).tap { |file| file.dirname.mkpath }.write("#{body}\n") }
      build.tap do |app|
        app.initialize!
        app.routes.draw do
          get "books", to: "books#index"
          mount RailsDbInspector::Engine, at: "/inspect"
        end
        app.load_tasks
      end
    end
  end

  def self.build
    Class.new(Rails::Application) do
      def self.name
        "HostApp::Application"
      end

      config.root = ROOT
      config.eager_load = false
      config.logger = Logger.new(nil)
      config.secret_key_base = "test"
      config.hosts.clear
      config.action_dispatch.show_exceptions = :none
      config.action_controller.allow_forgery_protection = false
    end
  end
end

RSpec.describe "The engine inside a Rails application" do
  include Rack::Test::Methods

  let(:app) { HostApp.boot }
  let(:store) { RailsDbInspector::QueryStore.instance }
  let(:connection) { ActiveRecord::Base.connection }
  let(:database) { nil }

  after(:all) { FileUtils.remove_entry(HostApp::ROOT) }

  before do
    # Models that earlier examples defined stay around until garbage collection
    allow(RailsDbInspector::ModelLoader).to receive(:concrete_models).and_wrap_original do |concrete_models|
      concrete_models.call.select { |model| model.name && model.name.safe_constantize.equal?(model) }
    end
    RailsDbInspector::SqlSubscriber.uninstall!
    app
    RailsDbInspector::SqlSubscriber.install!
    ActiveRecord::Base.establish_connection(database)
    connection.create_table(:authors, force: true) { |t| t.string :name; t.string :type }
    connection.create_table(:books, force: true) { |t| t.bigint :author_id }
    3.times { |number| Book.create!(author: Author.create!(name: "Author #{number}")) }
    store.clear!
  end

  after do
    ActiveRecord::Base.remove_connection
    store.clear!
  end

  def body
    CGI.unescapeHTML(last_response.body)
  end

  # Rails eager loads in production, and in test when CI is set.
  it "can be eager loaded" do
    loader = Rails.autoloaders.main

    expect { loader.eager_load_namespace(RailsDbInspector) }.not_to raise_error
  end

  it "finds an N+1 and names the action and line that caused it" do
    get "/books"
    get "/inspect"

    expect(last_response).to be_ok
    expect(body).to include("BooksController#index at app/controllers/books_controller.rb:3")
  end

  it "does not report a query that runs once in each of several requests" do
    get "/inspect"
    Book.where("id > 1").delete_all
    store.clear!
    4.times { get "/books" }
    get "/inspect/issues"

    expect(body).not_to include("in one request")
  end

  it "lists issues from the models, the schema, and captured queries" do
    get "/books"
    get "/inspect/issues"

    expect(last_response).to be_ok
    expect(body).to include("missing_not_null:authors.name", "missing_foreign_key:books.author_id", "3 identical authors queries")
    expect(body).not_to include("could not run")
  end

  it "folds a long run of similar issues, and shows a short one in full" do
    connection.create_table(:flags, force: true) { |t| 6.times { |number| t.boolean "flag_#{number}" } }
    get "/inspect/issues"

    expect(body).to include("3 more like this: nullable boolean", "nullable_boolean:flags.flag_5")
    expect(body.scan("<details").size).to eq 1
  ensure
    connection.drop_table(:flags, if_exists: true)
  end

  it "filters issues by severity and ignores an unknown one" do
    get "/inspect/issues?severity=info"
    expect(body).to include("missing_timestamps:authors")
    expect(body).not_to include("missing_not_null")

    get "/inspect/issues?severity=nope"
    expect(body).to include("missing_not_null")
  end

  it "serves issues as JSON" do
    get "/inspect/issues.json"

    expect(JSON.parse(last_response.body)["issues"].map { |issue| issue["key"] }).to include("missing_not_null:authors.name")
  end

  it "keeps its own queries out of the log" do
    get "/inspect/issues"
    get "/inspect/schema"

    expect(store.all).to be_empty
  end

  it "sends index suggestions to the schema page" do
    get "/inspect/schema"

    expect(last_response).to be_ok
    expect(last_response.body).to include("index_authors_on_type")
  end

  it "shows a captured query and explains it" do
    get "/books"
    id = store.all.first.id

    get "/inspect/queries/#{id}"
    expect(last_response).to be_ok
    get "/inspect/queries/#{id}/explain"
    expect(last_response).to be_ok
  end

  if DatabaseExamples::URLS.key?(:postgres)
    context "on PostgreSQL" do
      let(:database) { DatabaseExamples::URLS.fetch(:postgres) }

      before { Author.where(name: "Author 1").to_a }

      after { %i[books authors].each { |table| connection.drop_table(table, if_exists: true) } }

      it "explains a captured query that has bind parameters" do
        captured = store.all.last
        expect(captured.sql).to include("$1")

        get "/inspect/queries/#{captured.id}/explain"
        expect(last_response).to be_ok
        expect(body).to include("Seq Scan")
      end

      it "runs EXPLAIN ANALYZE on a captured query that has bind parameters" do
        RailsDbInspector.configuration.allow_explain_analyze = true

        get "/inspect/queries/#{store.all.last.id}/explain?analyze=true"
        expect(last_response).to be_ok
        expect(body).to include("EXPLAIN ANALYZE")
      end
    end
  end

  it "runs reads in the console and refuses writes" do
    post "/inspect/console/execute", sql: "SELECT name FROM authors ORDER BY id LIMIT 1"
    expect(JSON.parse(last_response.body)["rows"]).to eq [ [ "Author 0" ] ]

    post "/inspect/console/execute", sql: "WITH doomed AS (SELECT 1) DELETE FROM authors"
    expect(last_response.status).to eq 422
    expect(Author.count).to eq 3
  end

  it "styles every page without loading anything from another host" do
    get "/books"
    query = "/inspect/queries/#{store.all.first.id}"

    [ "/inspect", query, "#{query}/explain", "/inspect/issues", "/inspect/schema", "/inspect/console" ].each do |path|
      get path

      expect(last_response).to be_ok, path
      expect(last_response.body).to include(".bg-gray-50{"), path
      expect(last_response.body).not_to match(%r{(?:src|href)=["'](?:https?:)?//|@import|url\(["']?(?:https?:)?//}), path
    end
  end

  it "refreshes table statistics" do
    post "/inspect/schema/analyze_table", table: "authors"

    expect(JSON.parse(last_response.body)).to include("success" => true)
  end

  describe "rake rails_db_inspector:audit" do
    let(:task) { Rake::Task["rails_db_inspector:audit"].tap(&:reenable) }

    around do |example|
      saved = ENV.to_h.slice("FORMAT", "FAIL_ON")
      example.run
    ensure
      %w[FORMAT FAIL_ON].each { |name| ENV[name] = saved[name] }
    end

    it "prints a report and succeeds by default" do
      expect { task.invoke }.to output(/missing_not_null:authors\.name/).to_stdout
    end

    it "prints JSON" do
      ENV["FORMAT"] = "json"

      expect { task.invoke }.to output(satisfy { |text| JSON.parse(text)["issues"].any? }).to_stdout
    end

    it "exits with status 1 when FAIL_ON is reached" do
      ENV["FAIL_ON"] = "warning"

      expect { expect { task.invoke }.to raise_error(SystemExit) { |error| expect(error.status).to eq 1 } }.to output.to_stdout
    end
  end
end
