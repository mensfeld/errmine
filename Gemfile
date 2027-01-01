# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

group :development, :test do
  gem 'activesupport'
  gem 'rake'
  gem 'rspec'
  # Coverage runs only on Ruby 4.1, so SimpleCov may drop support for other versions
  gem 'simplecov', install_if: -> { RUBY_ENGINE == 'ruby' && RUBY_VERSION.start_with?('4.1.') }
  gem 'warning'
  gem 'webmock'
end
