# Auto Print Hold Slips

A Koha plugin that automatically generates and emails customizable
HTML hold slips to library printers when holds are placed.

Developed by Laura Escamilla - ByWater Solutions.

## Features

- Automatically generates hold slips when holds are placed.
- Supports holds placed through the staff interface and OPAC.
- Supports both title-level and item-level holds.
- Configures one printer email address per library.
- Routes slips according to the hold pickup library.
- Supports library-specific notice customization.
- Generates standalone UTF-8 HTML attachments.
- Uses Koha's existing email message queue.
- Provides a global enable/disable setting.
- Skips libraries without configured printer email addresses.
- Handles processing failures without interrupting hold placement.

## Requirements

- Koha 26.05 or later.
- Koha plugins enabled.
- Working outgoing email configuration.
- A running Koha email message queue processing cronjob.
- A printer or printing service that supports email-to-print
  functionality and HTML attachments.

Physical printer compatibility must be verified before production use.

## Installation

1. Download the plugin KPZ package.
2. Navigate to Administration > Manage plugins.
3. Upload the KPZ package.
4. Enable the plugin if necessary.
5. Open the plugin's configuration page.

Automatic printing is disabled by default.

## Configuration

1. Open the Auto Print Hold Slips plugin configuration page.
2. Enter the printer email address for each participating library.
3. Leave the email address blank for libraries that should not
   receive automatic hold slips.
4. Enable automatic printing.
5. Save the configuration.

Printer email addresses can be updated at any time.

## How It Works

The plugin uses Koha's after_hold_action hook and processes only
the place action.

When a hold is placed:

1. The plugin checks whether automatic printing is enabled.
2. The hold pickup library is identified.
3. The configured printer email address is retrieved.
4. The appropriate hold slip notice is rendered.
5. A standalone HTML attachment is generated.
6. An email is added to Koha's message queue.
7. Koha's email processing cronjob delivers the message.
8. The printer's email-to-print service processes the attachment.

The plugin does not generate additional slips when holds are
captured, suspended, resumed, transferred, filled, or cancelled.

The patron's home library and the item's holding library do not
determine printer routing.

## Customizing Hold Slips

Installation creates the following notice:

- Module: Circulation
- Code: AUTO_PRINT_HOLD_SLIP
- Name: Automatic hold placement slip
- Transport: Print
- Language: Default
- HTML: Enabled

To customize the slip:

1. Navigate to Tools > Notices and slips.
2. Locate AUTO_PRINT_HOLD_SLIP.
3. Edit the HTML content.
4. Save the notice.

A library-specific notice takes precedence over the global notice.
If no library-specific notice exists, the global notice is used.

Existing customized notices are preserved during plugin upgrades.

The plugin currently uses the default-language notice.

### Available Template Objects

| Object | Description |
| --- | --- |
| reserve | Hold information |
| branch | Hold pickup library |
| biblio | Bibliographic record |
| borrower | Patron information |
| item | Item information, when available |

Example Template Toolkit expressions:

    [% reserve.reserve_id %]
    [% branch.branchname | html %]
    [% borrower.firstname | html %]
    [% borrower.surname | html %]

Item information should be displayed conditionally because
title-level holds may not have an assigned item.

The default notice does not include patron-identifying information.
Libraries should consider patron privacy when customizing slips.

## Email Delivery

Each qualifying hold placement queues an email containing one
HTML attachment named:

    hold-slip-<reserve_id>.html

The email subject is:

    Hold request <reserve_id>

The plugin uses Koha's existing outgoing email infrastructure.
No separate printer API or printer driver is required.

Delivery timing depends on the email processing cronjob, SMTP
configuration, and the printer's email-to-print service.

Messages are not necessarily delivered immediately when a hold
is placed.

The plugin queues one message per qualifying placement event.
It does not guarantee exactly-once physical printing.

## Troubleshooting

If a hold slip is not printed:

1. Verify that the plugin is installed and enabled.
2. Verify that automatic printing is enabled.
3. Check the printer email address for the hold pickup library.
4. Verify that AUTO_PRINT_HOLD_SLIP exists and contains valid HTML.
5. Check Koha's message queue for the corresponding hold request.
6. Verify that the email processing cronjob is running.
7. Check outgoing SMTP configuration.
8. Verify that the printer accepts HTML attachments.
9. Check Koha logs for Auto Print Hold Slips warnings or errors.

A sent message confirms email delivery processing, not successful
physical printing.

System-wide email settings, including SendAllEmailsTo and NoticeBcc,
may affect message delivery and should be reviewed before enabling
automatic printing.

Printer messages are not associated with patron accounts. Koha's
standard manual resend workflow may clear the original recipient,
so verify the printer address before attempting a resend.

## Development and Testing

Run tests from the plugin repository within a configured Koha
development environment:

    prove -I. -v t/*.t

The test suite includes:

- Configuration and printer email validation.
- Notice installation and upgrade preservation.
- Library-specific notice selection.
- HTML rendering and MARC punctuation handling.
- Hold action filtering and failure handling.
- Email queue insertion and MIME attachment validation.
- UTF-8 attachment encoding.
- End-to-end hold placement integration.

The integration tests require the plugin to be installed, enabled,
and registered with Koha.

After adding or modifying plugin hooks in a development environment,
refresh plugin registration:

    cd /kohadevbox/koha
    perl misc/devel/install_plugins.pl
    restart_all

Database-backed tests must be run against a development or test
database, never a production database.

Temporary test records and configuration changes are rolled back.
Tests use fictional printer email addresses and do not send emails.

## Author

Laura Escamilla - ByWater Solutions
