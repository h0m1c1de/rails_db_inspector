# frozen_string_literal: true

require "spec_helper"

# Captures queries the way a host application does, then explains them.
RSpec.describe "Explaining captured queries" do
  let(:store) { RailsDbInspector::QueryStore.instance }

  before do
    RailsDbInspector::SqlSubscriber.uninstall!
    RailsDbInspector::SqlSubscriber.install!
  end

  after do
    RailsDbInspector::SqlSubscriber.uninstall!
    store.clear!
  end

  on_databases do |family|
    before do
      create_table(:notes) do |t|
        t.string :title
        t.integer :status
        t.binary :digest
        t.datetime :due_at
      end
      model("Note") { enum :status, { draft: 0, published: 1 } }
      Note.create!(title: "first", status: :published, digest: "\x00\xFF".b, due_at: Time.utc(2026, 1, 2))
      Note.create!(title: "second", status: :draft)
      store.clear!
    end

    def explain_last(**options)
      captured = store.all.last
      RailsDbInspector::Explain.for_connection(connection).explain(captured.sql, binds: captured.raw_binds, **options)
    end

    {
      "a string" => -> { Note.where(title: "first").to_a },
      "an enum" => -> { Note.where(status: :published).to_a },
      "a binary value" => -> { Note.where(digest: "\x00\xFF".b).to_a },
      "a time range" => -> { Note.where(due_at: Time.utc(2026)..Time.utc(2027)).to_a },
      "a list, a limit, and an offset" => -> { Note.where(id: [ 1, 2 ]).limit(5).offset(0).to_a },
      "nothing" => -> { Note.all.to_a }
    }.each do |description, run|
      it "explains a query filtered by #{description}, with and without ANALYZE" do
        run.call
        plans = [ explain_last, explain_last(analyze: true) ]

        expect(plans.map { |plan| plan[:plan] || plan[:rows] }).to all(be_present)
      end
    end

    it "explains writes without running them" do
      Note.where(title: "first").update_all(title: "changed")
      Note.update_all(title: "first")
      captured = store.all.first
      RailsDbInspector::Explain.for_connection(connection).explain(captured.sql, binds: captured.raw_binds)

      expect(Note.where(title: "changed")).to be_empty
    end

    if family == :postgres
      it "plans with the captured values, cast as ActiveRecord cast them" do
        Note.where(status: :published).to_a
        plan = explain_last(analyze: true)[:plan].first["Plan"]

        expect(plan["Filter"]).to include("status = 1")
        expect(plan["Actual Rows"]).to eq 1
      end
    end
  end
end
