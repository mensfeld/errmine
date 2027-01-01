# frozen_string_literal: true

require 'warning'

$VERBOSE = true

if Warning.respond_to?(:categories)
  (Warning.categories - %i[experimental]).each do |cat|
    Warning[cat] = true
  end
end

Warning.process do |warning|
  next unless warning.include?(Dir.pwd)
  next if warning.include?('_spec')
  next if warning.include?('vendor/')
  next if warning.include?('bundle/')
  next if warning.include?('.bundle/')

  raise "Warning in your code: #{warning}"
end

# Coverage runs only on Ruby 4.1. The Gemfile does not install SimpleCov on other versions
if RUBY_ENGINE == 'ruby' && RUBY_VERSION.start_with?('4.1.')
  require 'simplecov'
  SimpleCov.start do
    enable_coverage :branch
    minimum_coverage line: 95, branch: 80
    skip '/spec/'
  end
end

require 'webmock/rspec'
require 'errmine'
require 'errmine/middleware'

WebMock.disable_net_connect!

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.filter_run_when_matching :focus
  config.example_status_persistence_file_path = 'spec/examples.txt'
  config.disable_monkey_patching!
  config.warnings = true

  config.default_formatter = 'doc' if config.files_to_run.one?

  config.order = :random
  Kernel.srand config.seed

  config.before do
    Errmine.reset_configuration!
    Errmine::Notifier.instance.reset_cache!
    WebMock.reset!
  end
end

def configure_errmine
  Errmine.configure do |config|
    config.redmine_url = 'https://redmine.example.com'
    config.api_key = 'test-api-key'
    config.project_id = 'test-project'
    config.app_name = 'test-app'
  end
end

def sample_exception(message = 'Something went wrong')
  raise StandardError, message
rescue StandardError => e
  e
end

def sample_exception_with_class(klass, message = 'Something went wrong')
  raise klass, message
rescue StandardError => e
  e
end
