# Errmine changelog

## 0.3.1 (Unreleased)
- [Breaking] The Rails 7+ error subscriber now also reports handled errors of severity `:error`: `Rails.error.handle(severity: :error)`, `Rails.error.report(error, severity: :error)` and `Rails.error.unexpected(error, severity: :error)` create issues. Handled reports of severity `:warning` or `:info` stay ignored, so `Rails.error.handle`, `Rails.error.report` and `Rails.error.unexpected` with their default severity, and Active Job `discard_on`/`retry_on` with `report: true`, report nothing. Unhandled reports are sent whatever their severity, as before.
- [Fix] Report the context that Rails passes to the Rails 7+ error subscriber, instead of only `:user` (Rails never passes `:url`): the controller class and action, the job class (without its arguments) and custom keys (e.g. from `Rails.error.set_context`). The value of each context key that matches `filter_parameters`, also in nested hashes and `ActionController::Parameters`, is replaced with `[FILTERED]`. `tags` and `assigned_to_id` from the Rails context are shown as lines and do not set the issue's tags or assignee. Issues from the subscriber now get these extra description lines.
- [Fix] Include Redmine's validation errors in the warning for a failed request (e.g. `HTTP 422: Unprocessable Entity - Assignee is invalid` for an invalid `assigned_to_id`), instead of only the HTTP status.
- [Fix] Read the occurrence count that follows the error's checksum in the issue subject, and keep that checksum, instead of the first bracket group that looks like one. An all-digit checksum (e.g. `[my-app][12345678][3]`) was read as the count, and an `app_name` of 8 hex characters (e.g. `deadbeef`) as the checksum.

## 0.3.0 (2026-11-10)
- [Breaking] Require Ruby `>= 4.0.0`. Errmine 0.2.0 and earlier required Ruby `>= 3.3.0`.
- [Feature] Add the `assigned_to_id` option to `Errmine.create_issue` and `Errmine.notify` (in the context), and the `assigned_to_id` setting (default `nil`) as its default, to assign new issues to a Redmine user. Without either, Errmine sends no assignee and Redmine uses the project's default, as before.
- [Enhancement] Add Ruby warning category opt-in to test helpers.
- [Fix] Fix cache cleanup crashing with `NoMethodError` when the cache exceeds 500 entries within one cooldown, which dropped every new error until entries expired.
- [Fix] Report the next occurrence of an error whose report to Redmine failed (HTTP error, timeout, connection error) after 60 seconds (or the cooldown, if shorter) instead of dropping it for the whole cooldown, and log one warning with the error class and the failure.
- [Fix] Report errors whose message, backtrace or context has invalid UTF-8 or binary bytes, and `Errmine.create_issue` subjects or descriptions with such bytes, with those bytes replaced, instead of failing to build the Redmine request and never reporting them.
- [Fix] Replace the values of sensitive query parameters in the URL that `Errmine::Middleware` reports with `[FILTERED]`, instead of sending them to Redmine in clear text. Add the `filter_parameters` option (default: the Rails 7.1 list `passw email secret token _key crypt salt certificate otp ssn cvv cvc`); in Rails, the app's `config.filter_parameters` is added to it.

## 0.2.0 (2025-12-24)
- [Feature] Add app name to issue title for easy identification when multiple apps report to the same Redmine project.
- [Feature] Include app_name in checksum calculation so same errors in different apps create separate issues.
- [Feature] Add `Errmine.create_issue` method for creating custom Redmine issues with arbitrary subject, description, tracker, project, and tags.
- [Feature] Add tags support via the `tags` option for both exception reporting and custom issues.
- [Feature] Add `default_tags` configuration option for tags applied to all issues.
- [Maintenance] Update actions/checkout to v6 in CI.

## 0.1.1 (2025-12-23)
- [Fix] Fix file permissions for gem packaging.
- [Fix] Fix gemspec metadata duplicate URI warning.

## 0.1.0 (2025-12-23)

Initial release of Errmine - dead simple exception tracking for Redmine.

- [Feature] Automatic exception tracking to Redmine via REST API.
- [Feature] Issue deduplication using 8-character MD5 checksums based on exception class, message, and first application backtrace line.
- [Feature] Occurrence counter in issue subject (`[checksum][count] ExceptionClass: message`).
- [Feature] Rate limiting with configurable cooldown to prevent Redmine flooding.
- [Feature] Rails 7+ Error Reporting API integration via Railtie.
- [Feature] Rack middleware for exception handling in all Ruby web applications.
- [Feature] Manual notification API with custom context support.
- [Feature] Environment variable configuration (`ERRMINE_REDMINE_URL`, `ERRMINE_API_KEY`, `ERRMINE_PROJECT`, `ERRMINE_APP_NAME`).
- [Feature] Thread-safe in-memory cache with automatic cleanup.
- [Feature] Fail-safe error handling - never crashes your application.
- [Feature] Zero runtime dependencies - uses only Ruby stdlib.
