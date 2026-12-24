# frozen_string_literal: true

require "spec_helper"

RSpec.describe "The bundled stylesheet" do
  let(:root) { RailsDbInspector::Engine.root }
  let(:stylesheet) { root.join("app/assets/stylesheets/rails_db_inspector/application.css").read.delete("\\") }
  let(:source) { root.glob("app/{views,helpers}/**/*.{erb,rb}").map { |file| file.read(encoding: "UTF-8") }.join("\n") }

  # Numbered utilities such as bg-red-50, md:grid-cols-2 and py-1.5
  let(:utilities) { source.scan(%r{(?<![\w:.#&-])(?:[a-z]+:)*-?[a-z]+(?:-[a-z]+)*-\d+(?:[./]\d+)?(?![\w-])}).uniq - [ "utf-8" ] }

  it "defines the Tailwind classes the dashboard uses" do
    missing = utilities.reject { |name| stylesheet.match?(/\.#{Regexp.escape(name)}(?![\w.\/-])/) }

    expect(utilities).to include("bg-red-50", "hover:bg-gray-50")
    expect(missing).to be_empty, "Run bin/build_css. Missing: #{missing.join(", ")}"
  end
end
