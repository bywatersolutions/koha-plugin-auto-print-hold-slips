# Changelog

## Version 1.1.0 - 2026-12-22

### Added

- Configurable immediate or queued email delivery.
- Immediate processing of individual hold slip messages using
  Koha's existing message queue API.
- Holding library information available in custom notice templates.
- Automated integration tests for immediate delivery and
  sequential duplicate prevention.

### Changed

- Printer routing now uses the item's current holding library
  instead of the hold pickup library.
- Automatic hold slip generation is restricted to item-level holds.
- Existing configurations default to queued delivery.
- The configuration interface explains printer routing and
  available delivery methods.
- The holding library supplies the email sender address.

### Fixed

- Hold slips are no longer routed to the pickup library when
  the item is held at a different library.
- Libraries can request immediate delivery without waiting
  for the scheduled message processing cronjob.

### Known limitations

- Immediate delivery may increase hold placement response time
  when SMTP processing is slow.
- Concurrent message processing is not guaranteed to prevent
  duplicate delivery.
- Physical printer compatibility requires acceptance testing.
- Notice selection continues to use the hold pickup library.

## Version 0.9.1 - 2026-12-16

### Fixed

- Added missing KPZ build configuration.
- Synchronized plugin and package release versions.

## Version 0.9.0 - 2026-12-16

Initial demonstration release.

### Added

- Automatic hold slip generation when holds are placed.
- Support for staff interface and OPAC hold placement.
- Support for title-level and item-level holds.
- Configurable printer email addresses for each library.
- Printer routing based on the hold pickup library.
- Customizable HTML hold slip notices.
- Library-specific notice templates.
- UTF-8 HTML email attachments.
- Integration with Koha's email message queue.
- Global automatic printing enable/disable setting.
- Printer email address validation.
- Error handling that preserves normal hold placement.
- Automated configuration, notice, hold action, email queue,
  and integration tests.
- Installation, configuration, and troubleshooting documentation.

### Known limitations

- Delivery timing depends on Koha's email processing cronjob.
- Physical printer compatibility requires acceptance testing.
- Hold slip rendering uses the default-language notice.
