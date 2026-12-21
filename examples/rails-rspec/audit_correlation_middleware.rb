# frozen_string_literal: true

class AuditCorrelationMiddleware
  def initialize(app)
    @app = app
  end

  def call(env)
    run = env["HTTP_X_AUDIT_RUN_ID"]
    id = env["HTTP_X_AUDIT_CASE_ID"]
    return @app.call(env) unless enabled? && run.is_a?(String) && id.is_a?(String)
    return @app.call(env) unless /\A[a-zA-Z0-9_-]{1,64}\z/.match?(run.b) && /\A[A-Z]{2,12}-[0-9]{3}\z/.match?(id.b)

    tags = { "audit_run_id" => run, "audit_case_id" => id }
    with_context(tags) do
      Appsignal.add_tags(tags) if defined?(Appsignal) && Appsignal.respond_to?(:add_tags)
      if defined?(Sentry) && Sentry.respond_to?(:with_scope) && Sentry.respond_to?(:set_tags)
        Sentry.with_scope do
          Sentry.set_tags(tags)
          @app.call(env)
        end
      else
        @app.call(env)
      end
    end
  end

  private

  def enabled?
    environments = [ENV["RAILS_ENV"], ENV["RACK_ENV"]].compact
    environments << Rails.env.to_s if defined?(Rails) && Rails.respond_to?(:env)
    environments.reject!(&:empty?)
    ENV["FILE_AUDIT"] == "1" && environments.any? &&
      environments.all? { |name| %w[test development staging].include?(name) }
  end

  def with_context(tags, &block)
    OpenTelemetry::Trace.current_span.add_attributes(tags) if defined?(OpenTelemetry::Trace)
    return yield unless defined?(OpenTelemetry::Baggage) && defined?(OpenTelemetry::Context)

    # Jobs need host-side propagation and a span processor to copy baggage to worker spans.
    context = tags.reduce(OpenTelemetry::Context.current) do |ctx, (key, value)|
      OpenTelemetry::Baggage.set_value(key, value, context: ctx)
    end
    OpenTelemetry::Context.with_current(context, &block)
  end
end
