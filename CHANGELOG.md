# Changelog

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
