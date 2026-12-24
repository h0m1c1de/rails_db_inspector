source "https://rubygems.org"

# Specify your gem's dependencies in rails_db_inspector.gemspec.
gemspec

gem "puma"
gem "sqlite3"

# Testing
gem "rspec-rails"
gem "simplecov", require: false

# Real database servers for spec/integration. Install with:
#   bundle config set --local with databases
group :databases, optional: true do
  gem "pg"
  gem "trilogy"
end

# Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
gem "rubocop-rails-omakase", require: false

# Start debugger with binding.b [https://github.com/ruby/debug]
# gem "debug", ">= 1.0.0"
