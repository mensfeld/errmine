# frozen_string_literal: true

require 'active_support'
require 'active_support/error_reporter'
require 'active_support/execution_context'

# Minimal stand-in for Rails, so the Railtie loads without a Rails app
module Rails
  class << self
    def version
      nil
    end

    def error
      nil
    end
  end

  class Railtie
    Config = Struct.new(:after_initialize_blocks) do
      def after_initialize(&block)
        after_initialize_blocks << block
      end
    end

    class << self
      def initializers
        @initializers ||= []
      end

      def initializer(_name, &block)
        initializers << block
      end

      def config
        @config ||= Config.new([])
      end
    end
  end
end

require 'errmine/railtie'

RSpec.describe Errmine::Railtie do
  describe 'after_initialize' do
    it 'adds the String, Symbol and Regexp entries of the app filter_parameters' do
      app = double(config: double(filter_parameters: ['pin', :iban, /\Acode\z/, ->(_k, _v) {}, 'token']))

      described_class.config.after_initialize_blocks.each { |block| block.call(app) }

      expect(Errmine.configuration.filter_parameters).to eq(
        %w[passw email secret token _key crypt salt certificate otp ssn cvv cvc] + ['pin', :iban, /\Acode\z/]
      )
    end
  end

  describe 'initializer' do
    let(:error_reporter) { double(subscribe: nil) }

    before do
      allow(Rails).to receive_messages(version: version, error: error_reporter)
    end

    context 'with Rails 7+' do
      let(:version) { '7.1.0' }

      it 'subscribes an ErrorSubscriber' do
        described_class.initializers.each { |block| block.call(nil) }

        expect(error_reporter).to have_received(:subscribe).with(instance_of(described_class::ErrorSubscriber))
      end
    end

    context 'with Rails older than 7' do
      let(:version) { '6.1.0' }

      it 'does not subscribe' do
        described_class.initializers.each { |block| block.call(nil) }

        expect(error_reporter).not_to have_received(:subscribe)
      end
    end
  end

  describe 'ErrorSubscriber#report' do
    let(:subscriber) { described_class::ErrorSubscriber.new }
    let(:error) { sample_exception }

    before { allow(Errmine).to receive(:notify) }

    it 'ignores handled errors' do
      subscriber.report(error, handled: true, severity: :warning)

      expect(Errmine).not_to have_received(:notify)
    end

    it 'passes url, user, source and severity' do
      subscriber.report(
        error, handled: false, severity: :error, context: { url: '/x', user: 42 }, source: 'application'
      )

      expect(Errmine).to have_received(:notify)
        .with(error, { url: '/x', user: '42', source: 'application', severity: :error })
    end

    it 'passes only what is present' do
      subscriber.report(error, handled: false, severity: nil)

      expect(Errmine).to have_received(:notify).with(error, {})
    end

    it 'warns instead of raising when notify fails' do
      allow(Errmine).to receive(:notify).and_raise(StandardError, 'boom')
      allow(subscriber).to receive(:warn)

      expect { subscriber.report(error, handled: false, severity: :error) }.not_to raise_error
      expect(subscriber).to have_received(:warn).with('[Errmine] Error subscriber failed: boom')
    end
  end

  describe 'ErrorSubscriber with ActiveSupport::ErrorReporter' do
    let(:reporter) { ActiveSupport::ErrorReporter.new(described_class::ErrorSubscriber.new) }
    let(:controller_class) do
      Class.new do
        def self.name = 'BoomController'

        def action_name = 'show'
      end
    end
    let(:job_class) do
      Class.new do
        def self.name = 'BoomJob'

        def job_id = 'abc-123'

        def arguments = ['secret argument']
      end
    end

    before do
      configure_errmine

      stub_request(:get, %r{redmine\.example\.com/issues\.json})
        .to_return(status: 200, body: { 'issues' => [] }.to_json, headers: { 'Content-Type' => 'application/json' })
      stub_request(:post, %r{redmine\.example\.com/issues\.json})
        .to_return(status: 201, body: { 'issue' => { 'id' => 1 } }.to_json)
    end

    after { ActiveSupport::ExecutionContext.clear }

    def reported_description
      description = nil
      expect(WebMock).to(have_requested(:post, %r{redmine\.example\.com/issues\.json}).with do |request|
        description = JSON.parse(request.body)['issue']['description']
      end)
      description
    end

    def record(context: {})
      reporter.record(context: context) { raise ArgumentError, 'boom' }
    rescue ArgumentError
      nil
    end

    it 'shows the controller class and action that Rails sets in the execution context' do
      ActiveSupport::ExecutionContext[:controller] = controller_class.new

      reporter.report(sample_exception, handled: false, source: 'application.action_dispatch')

      expect(reported_description).to include('**Controller:** BoomController#show')
        .and include('**Source:** application.action_dispatch')
        .and include('**Severity:** error')
    end

    it 'shows the job class without its arguments' do
      ActiveSupport::ExecutionContext[:job] = job_class.new

      reporter.report(sample_exception, handled: false)

      expect(reported_description).to include('**Job:** BoomJob')
      expect(reported_description).not_to include('secret argument')
    end

    it 'keeps custom context keys' do
      record(context: { user: 'u@x', section: 'admin' })

      expect(reported_description).to include('**User:** u@x').and include('**Section:** admin')
    end

    it 'filters the values of context keys that match filter_parameters' do
      Errmine.configuration.filter_parameters += [:iban]

      record(context: { api_token: 'tok-value', iban: 'PL61', section: 'admin' })

      expect(reported_description).to include('**Api_token:** [FILTERED]')
        .and include('**Iban:** [FILTERED]')
        .and include('**Section:** admin')
      expect(reported_description).not_to include('tok-value')
      expect(reported_description).not_to include('PL61')
    end

    it 'filters nested values whose keys match filter_parameters' do
      params = { 'user' => { 'password' => 'hunter2', 'name' => 'Ann' }, 'list' => [{ 'otp' => '1' }] }

      record(context: { params: params })

      expect(reported_description).to include('[FILTERED]').and include('Ann')
      expect(reported_description).not_to include('hunter2')
      expect(reported_description).not_to include('"otp" => "1"')
    end

    it 'filters nested values of ActionController::Parameters-like values' do
      params_class = Struct.new(:params) do
        def to_unsafe_h = params

        def to_s = params.to_s
      end

      record(context: { params: params_class.new({ 'user' => { 'password' => 'hunter2', 'name' => 'Ann' } }) })

      expect(reported_description).to include('[FILTERED]').and include('Ann')
      expect(reported_description).not_to include('hunter2')
    end

    it 'shows tags and assigned_to_id as lines instead of using them as options' do
      record(context: { tags: { feature: 'checkout' }, assigned_to_id: 'ops-team' })

      expect(WebMock).to(have_requested(:post, %r{redmine\.example\.com/issues\.json}).with do |request|
        issue = JSON.parse(request.body)['issue']
        issue['description'].include?('**Tags:** {feature: "checkout"}') &&
          issue['description'].include?('**Assigned_to_id:** ops-team') &&
          !issue.key?('tag_list') && !issue.key?('assigned_to_id')
      end)
    end

    it 'skips nil context values' do
      record(context: { section: nil })

      expect(reported_description).not_to include('**Section:**')
    end

    it 'keeps controller and job values that are not a controller or a job' do
      record(context: { controller: 'admin', job: 'nightly' })

      expect(reported_description).to include('**Controller:** admin').and include('**Job:** nightly')
    end

    it 'does not report handled errors' do
      reporter.handle(context: { section: 'admin' }) { raise ArgumentError, 'boom' }

      expect(WebMock).not_to have_requested(:post, %r{redmine\.example\.com/issues\.json})
    end
  end
end
