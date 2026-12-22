<p align="center">
  <img src="misc/logo.png" alt="Errmine" width="600"/>
</p>

# Errmine

[![Gem Version](https://badge.fury.io/rb/errmine.svg)](http://badge.fury.io/rb/errmine)

Dead simple, zero-dependency exception tracking for Redmine.

Errmine automatically creates and updates Redmine issues from Ruby/Rails exceptions. When an error occurs, it creates a new issue. When the same error occurs again after the cooldown, it increments a counter and adds a journal note instead of creating duplicates.

```
[my-app][a1b2c3d4][47] NoMethodError: undefined method 'foo' for nil...
```

## Why Errmine?

If you already use Redmine for project management, Errmine lets you track production errors without adding another service to your stack.

**vs. Sentry, Honeybadger, Airbrake, etc.**
- No external service, no monthly fees, no data leaving your infrastructure
- Errors live alongside your tasks and documentation in Redmine
- No new UI to learn - just Redmine issues

**vs. Exception Notification gem**
- Automatic deduplication - same error updates existing issue instead of creating duplicates
- Rate limiting prevents inbox/Redmine flooding during error storms
- Occurrence counter in the subject - counts the reports that passed the cooldown, not every occurrence (at most one per error per cooldown period in each process)

**vs. Rolling your own**
- Zero dependencies - uses only Ruby stdlib
- Handles edge cases: rate limiting, timeouts, thread safety, fail-safe error handling (reporting is synchronous, see [Synchronous Reporting](#synchronous-reporting))
- Works out of the box with Rails 7+ Error Reporting API

## Features

- **Zero dependencies** - Uses only Ruby stdlib (net/http, json, digest, uri)
- **Automatic deduplication** - Same errors update existing issues instead of creating duplicates (no lock across processes, see [Deduplication](#deduplication))
- **Rate limiting** - Prevents flooding Redmine during error loops
- **Rails integration** - Works with Rails 7+ Error Reporting API or as Rack middleware
- **Thread-safe** - Safe to use in multi-threaded environments
- **Fail-safe** - Never crashes your application, logs errors to stderr (reporting still blocks the caller, see [Synchronous Reporting](#synchronous-reporting))

## Installation

Errmine requires Ruby `>= 4.0.0`.

Add to your Gemfile:

```ruby
gem 'errmine'
```

Then run:

```bash
bundle install
```

## Configuration

### Environment Variables

Errmine reads these environment variables as defaults:

- `ERRMINE_REDMINE_URL` - Redmine server URL
- `ERRMINE_API_KEY` - API key for authentication
- `ERRMINE_PROJECT` - Project identifier (default: `'bug-tracker'`)
- `ERRMINE_APP_NAME` - Application name (default: `'unknown'`)

### Rails

Create an initializer:

```ruby
# config/initializers/errmine.rb
Errmine.configure do |config|
  config.redmine_url = ENV['ERRMINE_REDMINE_URL']
  config.api_key     = ENV['ERRMINE_API_KEY']
  config.project_id  = 'my-project'
  config.tracker_id  = 1                    # Default: 1 (Bug)
  config.app_name    = Rails.application.class.module_parent_name
  config.cooldown    = 300                  # Default: 300 seconds
end
```

When `ERRMINE_REDMINE_URL` or `ERRMINE_API_KEY` is unset (for example in development or test), the app still boots and Errmine sends nothing to Redmine.

### Plain Ruby

```ruby
require 'errmine'

Errmine.configure do |config|
  config.redmine_url = 'https://redmine.example.com'
  config.api_key     = 'your-redmine-api-key'
  config.project_id  = 'my-project'
end
```

### Configuration Options

| Option | Default | Description |
|--------|---------|-------------|
| `redmine_url` | `ENV['ERRMINE_REDMINE_URL']` | Redmine server URL (required) |
| `api_key` | `ENV['ERRMINE_API_KEY']` | API key for authentication (required) |
| `project_id` | `ENV['ERRMINE_PROJECT']` or `'bug-tracker'` | Redmine project identifier |
| `tracker_id` | `1` | Tracker ID (usually 1 = Bug) |
| `app_name` | `ENV['ERRMINE_APP_NAME']` or `'unknown'` | Application name shown in issues |
| `default_tags` | `[]` | Tags (array of strings) added to every issue Errmine creates |
| `assigned_to_id` | `nil` | Redmine user ID that new issues are assigned to. When `nil`, Errmine sends no assignee and Redmine uses the project's default |
| `enabled` | `true` | Enable/disable notifications and custom issues |
| `cooldown` | `300` | Seconds between same-error notifications (after a failed report, the next occurrence is reported after 60 seconds, or after the cooldown if it is shorter) |
| `filter_parameters` | `%w[passw email secret token _key crypt salt certificate otp ssn cvv cvc]` | Query parameter names whose values the middleware replaces with `[FILTERED]`, and Rails error context keys whose values the Rails 7+ subscriber replaces with `[FILTERED]`. Strings and symbols match any part of the name, case-insensitively; regexps match with `match?`. In Rails, the app's `config.filter_parameters` (strings, symbols, regexps; procs are skipped) is added after initialization |

## Usage

### Rails 7+ (Automatic)

Errmine automatically subscribes to Rails' error reporting API via a Railtie. Unhandled exceptions are reported automatically. No additional setup required.

- Unhandled reports are sent whatever their severity. Handled reports are sent only when their severity is `:error`, for example `Rails.error.handle(severity: :error)`, `Rails.error.report(error, severity: :error)` or `Rails.error.unexpected(error, severity: :error)`. Handled reports of severity `:warning` or `:info` are ignored: `Rails.error.handle` and `Rails.error.report` with their default severity, `Rails.error.unexpected` with its default severity (in production), and Active Job `discard_on`/`retry_on` with `report: true`
- The issue gets the context that Rails passes: `**Controller:**` with the controller class and action (for example `UsersController#show`), `**Job:**` with the job class (without its arguments), and one `**Key:** value` line for every other key, for example from `Rails.error.set_context` or `Rails.error.record(context: { section: 'admin' })`. It also gets `**Source:**` and `**Severity:**` lines
- The value of each context key that matches `filter_parameters` is replaced with `[FILTERED]`, also for keys of nested hashes and `ActionController::Parameters` (for example `params: { user: { password: '...' } }`)
- `tags` and `assigned_to_id` from the Rails context are shown as lines only: they do not set the issue's tags or assignee as they do in `Errmine.notify`
- Rails does not pass the request URL to the subscriber. Add `Errmine::Middleware` (below) to get `**URL:**` and `**Method:**` lines for controller errors

### Rack Middleware

For all Rails versions or any Rack-based application:

```ruby
# config/application.rb (Rails)
config.middleware.use Errmine::Middleware

# or config.ru (Sinatra, etc.)
require 'errmine'
require 'errmine/middleware'
use Errmine::Middleware
```

In Rails 7+, a controller error reaches both the middleware and the Rails subscriber. The cooldown makes this one report: the middleware reports first, with its context, and the subscriber's report of the same error is skipped. With `cooldown = 0`, the error is reported twice, so one occurrence counts as two.

Outside Rails, `require 'errmine'` does not load `Errmine::Middleware`. Require `errmine/middleware` before you use it. In Rails, the Railtie loads it.

The middleware captures request context (URL, HTTP method, user via Warden). The URL includes the query string, with the value of each parameter that matches `filter_parameters` replaced with `[FILTERED]` (for example `/password/edit?reset_password_token=[FILTERED]&page=2`). If a parameter name cannot be decoded, the whole query is replaced: `/path?[FILTERED]`.

### What Is Not Reported

Some errors are not reported, or are reported only by `Errmine::Middleware`:

- Errors in rake tasks are not reported: Rails does not pass them to its error reporting API, and Errmine has no rake integration. On Rails 7.1 and later, errors in `bin/rails runner` are reported
- `ActionController::RoutingError` (no route matches) is not reported: Rails raises it in its own middleware after the request has passed back through `Errmine::Middleware`, and does not pass it to its error reporting API
- `ActiveRecord::RecordNotFound` (404) raised in a controller is reported only by `Errmine::Middleware`: during a request, Rails does not pass it to its error reporting API, so the Rails 7+ subscriber does not report it

### Manual Notification

Report exceptions manually with custom context:

```ruby
begin
  risky_operation
rescue => e
  Errmine.notify(e, {
    url: request.filtered_path,
    user: current_user&.email,
    tags: ['checkout'],
    custom_field: 'any value'
  })
  raise
end
```

- Errmine does not filter a `url` you pass. In Rails, `request.filtered_path` gives the path and query with `config.filter_parameters` applied; `request.url` holds every query value in clear text
- When set, `url` and `user` add the `**URL:**` and `**User:**` lines to the issue description. Every other key adds one `**Key:** value` line, with the key name capitalized and the value as Ruby text, for example `**Custom_field:** any value`
- `tags` is optional, an array of strings. When the report creates a new issue, the issue gets `default_tags` plus these tags, without duplicates
- The issue description also gets a `**Tags:**` line with these tags as a Ruby array, for example `**Tags:** ["checkout"]` (without `default_tags`)
- When a report that passes the cooldown finds an open issue for the error, it updates that issue and ignores `tags`: Errmine adds no tags to the issue and no tags line to the journal note
- `assigned_to_id` is optional, a Redmine user ID. When the report creates a new issue, the issue is assigned to this user instead of the configured `assigned_to_id`. It also adds an `**Assigned_to_id:**` line to the description. Updates of an open issue do not change its assignee

### rescue_from in Controllers

```ruby
class ApplicationController < ActionController::Base
  rescue_from StandardError do |e|
    Errmine.notify(e, {
      url: request.filtered_path,
      user: current_user&.email
    })
    raise e
  end
end
```

### Custom Issues

Create a Redmine issue with your own subject and description:

```ruby
Errmine.create_issue(
  subject: 'Nightly import failed',
  description: 'The import stopped at row 1200.',
  tags: ['import']
)
```

- `subject` and `description` are required; the description uses Textile format
- `project_id`, `tracker_id` and `assigned_to_id` are optional and default to the configured values. Without any `assigned_to_id`, Redmine assigns the project's default assignee
- `tags` is optional; the issue gets `default_tags` plus these tags, without duplicates
- When `enabled` is `false`, it creates no issue and returns `nil`
- Otherwise each call creates a new issue with one HTTP request, in the calling thread: no checksum, no deduplication, no cooldown
- Returns the created issue as a Hash (the `issue` object from Redmine's response), or `nil` when Errmine gets no created issue back (disabled, or the request or response failed). After a read timeout or an unreadable response, Redmine can still have created the issue. Errmine logs its own failures to stderr and does not raise them

### Disabling Notifications

```ruby
Errmine.configure do |config|
  config.enabled = Rails.env.production?
end
```

## How It Works

### Checksum Generation

Each exception gets an 8-character MD5 checksum based on:
- Application name (`app_name`)
- Exception class name
- Exception message
- First application backtrace line (containing `/app/`), or the first backtrace line if none contains `/app/`

The same error in two applications with different `app_name` values creates two separate issues.

```
MD5("my-app:NoMethodError:undefined method 'foo':app/controllers/users_controller.rb:45")[0..7]
# => "a1b2c3d4"
```

### Deduplication

1. Search Redmine for open issues containing `[{checksum}]` in the subject
2. If found: increment the counter in the subject and add a journal note with the new count, the time, `URL:` and `User:` lines when `url` and `user` are set in the context, and the first 10 backtrace lines (see [Journal Note](#journal-note-on-subsequent-occurrences))
3. If not found: create new issue

The rate limit cache is per process, and the search and the create have no lock across processes. Two processes (for example, two web server workers) that report the same new error at the same time can both find no issue and create two issues.

### Rate Limiting

To prevent flooding Redmine during error loops:

- Each checksum is cached with the time of its last report that passed the cooldown; reports inside the cooldown are dropped and do not restart it
- Same error won't hit Redmine more than once per cooldown period (default: 5 minutes) in each process, unless the report fails
- When a report fails (HTTP error status, timeout, connection error), Errmine logs one warning to stderr and does not resend that occurrence. The next occurrence of the same error after 60 seconds (or after the cooldown, if it is shorter) is reported, instead of being dropped for the whole cooldown. During a Redmine outage the same error can call Redmine once per 60 seconds or once per cooldown, whichever is shorter, in each process
- Cache is automatically cleaned when it exceeds 500 entries

### Synchronous Reporting

`Errmine.notify` runs in the thread that reports the error. This includes the Rack middleware and the Rails error subscriber, so the request or job waits until Errmine finishes.

- Each report that passes the cooldown makes up to 2 HTTP requests to Redmine: a search, then a create or an update
- Each request has a 5-second connect timeout (`CONNECT_TIMEOUT`) and a 10-second read timeout (`READ_TIMEOUT`)
- Errmine's own failures (timeouts, connection and HTTP errors) never raise into your application: Errmine logs them to stderr and `Errmine.notify` returns `nil`

## Redmine Setup

1. **Enable REST API**: Administration > Settings > API > Enable REST web service
2. **Create an API key**: My Account > API access key > Show/Reset
3. **Create a project** for error tracking (or use existing one)
4. **Permissions**: The API user needs:
   - View issues
   - Add issues
   - Edit issues
   - Add notes

## Issue Format

### Subject

```
[{app_name}][{checksum}][{count}] {ExceptionClass}: {truncated message}
```

Example: `[my-app][a1b2c3d4][47] NoMethodError: undefined method 'foo' for nil...`

### Description (Textile format)

```textile
**Exception:** @NoMethodError@
**Message:** undefined method 'foo' for nil:NilClass
**App:** my-app
**First seen:** 2025-01-15 10:30:00

**URL:** /users/123
**User:** user@example.com

h3. Backtrace

<pre>
app/controllers/users_controller.rb:45:in `show'
app/controllers/application_controller.rb:12:in `authenticate'
</pre>
```

The `Backtrace` section holds the first 20 backtrace lines, or `No backtrace available` when the exception has no backtrace.

### Journal Note (on subsequent occurrences)

```textile
Occurred again (*47x*) at 2025-01-15 10:35:00

URL: /users/456
User: user@example.com

<pre>
app/controllers/users_controller.rb:45:in `show'
</pre>
```

The `URL:` and `User:` lines appear when `url` and `user` are set in the context. Other context keys do not appear in the note.

## License

MIT License. See [LICENSE](LICENSE) for details.
