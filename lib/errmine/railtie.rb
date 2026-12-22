# frozen_string_literal: true

require_relative 'middleware'

module Errmine
  # Rails integration via Railtie.
  # Automatically subscribes to Rails 7+ Error Reporting API when available.
  class Railtie < Rails::Railtie
    initializer 'errmine.configure_rails_initialization' do |_app|
      Rails.error.subscribe(ErrorSubscriber.new) if Rails.version >= '7.0'
    end

    config.after_initialize do |app|
      rails_filters = app.config.filter_parameters.select do |filter|
        filter.is_a?(String) || filter.is_a?(Symbol) || filter.is_a?(Regexp)
      end

      Errmine.configuration.filter_parameters |= rails_filters
    end

    # Error subscriber for Rails 7+ Error Reporting API
    class ErrorSubscriber
      # Context keys that Errmine.notify reads as options; from Rails they are only shown in the issue
      NOTIFY_OPTIONS = %w[tags assigned_to_id].freeze

      # Called by Rails when an error is reported
      #
      # Reports unhandled errors of any severity and handled errors of severity `:error`.
      # Handled `:warning` and `:info` reports are ignored.
      #
      # @param error [Exception] the reported error
      # @param handled [Boolean] whether the error was handled
      # @param severity [Symbol] the error severity
      # @param context [Hash]
      # @param source [String, nil] the error source
      # @return [void]
      def report(error, handled:, severity:, context: {}, source: nil)
        return unless notifiable?(handled, severity)

        errmine_context = {}
        context.each do |key, value|
          next if value.nil?

          errmine_key = NOTIFY_OPTIONS.include?(key.to_s) ? key.to_s : key
          errmine_context[errmine_key] = context_value(key, value)
        end
        errmine_context[:source] = source if source
        errmine_context[:severity] = severity if severity

        Errmine.notify(error, errmine_context)
      rescue StandardError => e
        warn "[Errmine] Error subscriber failed: #{e.message}"
      end

      private

      # Whether a report reaches Redmine for the given handled flag and severity
      #
      # @param handled [Boolean] whether the error was handled
      # @param severity [Symbol] the error severity
      # @return [Boolean] whether Errmine.notify should be called
      def notifiable?(handled, severity)
        !handled || severity == :error
      end

      # Prepares a Rails context value for the issue
      #
      # @param key [Symbol, String] the context key
      # @param value [Object] the context value
      # @return [Object] the value to report
      def context_value(key, value)
        return Middleware::FILTERED if Errmine.configuration.filter_parameter?(key.to_s)

        case key.to_s
        when 'user' then value.to_s
        when 'controller' then describe_controller(value)
        when 'job' then describe_job(value)
        else filter_nested(value)
        end
      end

      # Filters the values of nested Hash (or ActionController::Parameters) keys that match filter_parameters
      #
      # @param value [Object] a context value
      # @return [Object] the value with nested sensitive values filtered
      def filter_nested(value)
        value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)

        case value
        when Hash
          value.to_h do |key, nested|
            filtered = Errmine.configuration.filter_parameter?(key.to_s)
            [key, filtered ? Middleware::FILTERED : filter_nested(nested)]
          end
        when Array then value.map { |nested| filter_nested(nested) }
        else value
        end
      end

      # Describes the controller Rails passes in the context
      #
      # @param controller [Object] the controller Rails passes in the context
      # @return [Object] the controller class and action, e.g. "UsersController#show"
      def describe_controller(controller)
        return controller unless controller.respond_to?(:action_name)

        "#{controller.class.name}##{controller.action_name}"
      end

      # Describes the job Rails passes in the context
      #
      # @param job [Object] the job Rails passes in the context
      # @return [Object] the job class, without its arguments
      def describe_job(job)
        job.respond_to?(:job_id) ? job.class.name : job
      end
    end
  end
end
